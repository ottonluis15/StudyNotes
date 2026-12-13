import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';
import '../../../data/remote/supabase/supabase_rest_gateway.dart';
import '../../../data/sync/sync_engine.dart';
import '../../../data/sync/sync_gateway.dart';
import '../../../data/sync/sync_models.dart';
import '../../../data/sync/sync_session_store.dart';
import '../../editor/application/note_images.dart';

/// Gateway remoto injetável (Supabase REST em produção; substituível em testes).
final syncGatewayProvider = Provider<RemoteSyncGateway>((ref) {
  return SupabaseRestGateway();
});

/// Armazenamento isolado da sessão fora do `.studybackup`.
final syncSessionStoreProvider = Provider<SyncSessionStore>((ref) {
  return FileSyncSessionStore();
});

/// Motor de sincronização vinculado ao banco local SQLite.
final syncEngineProvider = Provider<SyncEngine>((ref) {
  final db = ref.watch(databaseProvider);
  return SyncEngine(
    db: db,
    images: NoteImages(db),
    gateway: ref.watch(syncGatewayProvider),
    sessionStore: ref.watch(syncSessionStoreProvider),
  );
});

/// Contador reativo de entidades locais pendentes na fila `sync_outbox`.
final pendingSyncCountProvider = StreamProvider<int>((ref) {
  return ref.watch(syncEngineProvider).watchPendingCount();
});

@immutable
class SyncUiState {
  const SyncUiState({
    this.config = const SyncConfig(),
    this.phase = SyncPhase.disabled,
    this.statusMessage,
    this.lastReport,
    this.recentConflicts = const [],
    this.initialized = false,
  });

  final SyncConfig config;
  final SyncPhase phase;
  final String? statusMessage;
  final SyncReport? lastReport;
  final List<SyncConflictRecord> recentConflicts;
  final bool initialized;

  bool get isBusy => phase == SyncPhase.syncing;

  SyncUiState copyWith({
    SyncConfig? config,
    SyncPhase? phase,
    String? statusMessage,
    bool clearMessage = false,
    SyncReport? lastReport,
    List<SyncConflictRecord>? recentConflicts,
    bool? initialized,
  }) {
    return SyncUiState(
      config: config ?? this.config,
      phase: phase ?? this.phase,
      statusMessage:
          clearMessage ? null : (statusMessage ?? this.statusMessage),
      lastReport: lastReport ?? this.lastReport,
      recentConflicts: recentConflicts ?? this.recentConflicts,
      initialized: initialized ?? this.initialized,
    );
  }
}

/// Controlador de estado da sincronização opcional e retomada automática.
class SyncController extends Notifier<SyncUiState> {
  bool _running = false;

  @override
  SyncUiState build() {
    unawaited(_loadInitial());
    return const SyncUiState();
  }

  Future<void> _loadInitial() async {
    try {
      final engine = ref.read(syncEngineProvider);
      final config = await engine.loadConfig();
      final conflicts = await engine.loadRecentConflicts();
      state = SyncUiState(
        config: config,
        phase: !config.enabled
            ? SyncPhase.disabled
            : config.lastSyncAtMs > 0
                ? SyncPhase.synced
                : SyncPhase.idle,
        recentConflicts: conflicts,
        initialized: true,
      );
    } catch (_) {
      state = state.copyWith(initialized: true);
    }
  }

  /// Ativa ou pausa a sincronização sem apagar dados locais nem exigir conta imediata.
  Future<void> setEnabled(bool enabled) async {
    final engine = ref.read(syncEngineProvider);
    await engine.setEnabled(enabled);
    final config = await engine.loadConfig();
    state = state.copyWith(
      config: config,
      phase: enabled ? SyncPhase.idle : SyncPhase.disabled,
      statusMessage: enabled
          ? (config.isSignedIn
              ? 'Sincronização reativada.'
              : 'Configure o servidor Supabase e entre na sua conta para sincronizar.')
          : 'Sincronização pausada. Seus dados continuam salvos localmente.',
    );
    if (enabled && config.isSignedIn && config.isConfigured) {
      await syncNow(silent: true);
    }
  }

  /// Faz login ou cria conta no projeto Supabase configurado e inicia a 1ª sincronização.
  Future<void> authenticate({
    required String supabaseUrl,
    required String supabaseAnonKey,
    required String email,
    required String password,
    bool createAccount = false,
  }) async {
    if (_running) return;
    _running = true;
    state = state.copyWith(
      phase: SyncPhase.syncing,
      statusMessage:
          createAccount ? 'Criando conta...' : 'Autenticando na nuvem...',
    );
    try {
      final engine = ref.read(syncEngineProvider);
      final config = await engine.authenticate(
        supabaseUrl: supabaseUrl,
        supabaseAnonKey: supabaseAnonKey,
        email: email,
        password: password,
        createAccount: createAccount,
      );
      state = state.copyWith(
        config: config,
        phase: SyncPhase.idle,
        statusMessage: 'Conectado como ${config.userEmail ?? email}.',
      );
      _running = false;
      await syncNow();
    } on SyncNetworkException catch (e) {
      state = state.copyWith(
        phase: e.isOffline ? SyncPhase.offline : SyncPhase.error,
        statusMessage: e.message,
      );
    } catch (e) {
      state = state.copyWith(
        phase: SyncPhase.error,
        statusMessage: 'Falha ao autenticar: $e',
      );
    } finally {
      _running = false;
    }
  }

  /// Encerra a sessão remota preservando 100% dos dados locais.
  Future<void> signOut() async {
    if (_running) return;
    _running = true;
    try {
      final engine = ref.read(syncEngineProvider);
      final config = await engine.signOut();
      state = state.copyWith(
        config: config,
        phase: SyncPhase.disabled,
        statusMessage:
            'Sessão encerrada. Suas notas permanecem disponíveis offline.',
      );
    } finally {
      _running = false;
    }
  }

  /// Limpa o histórico visual de conflitos resolvidos.
  Future<void> clearConflicts() async {
    await ref.read(syncEngineProvider).clearRecentConflicts();
    state = state.copyWith(recentConflicts: const []);
  }

  /// Dispara sincronização silenciosa apenas quando habilitada e autenticada.
  Future<void> syncIfEnabled({bool silent = true}) async {
    final engine = ref.read(syncEngineProvider);
    final config = await engine.loadConfig();
    if (!config.enabled || !config.isConfigured || !config.isSignedIn) return;
    await syncNow(silent: silent);
  }

  /// Executa um ciclo completo de sincronização após gravar edições pendentes do editor.
  Future<void> syncNow({bool silent = false}) async {
    if (_running) return;
    _running = true;
    if (!silent) {
      state = state.copyWith(
        phase: SyncPhase.syncing,
        statusMessage: 'Sincronizando alterações...',
      );
    } else {
      state = state.copyWith(phase: SyncPhase.syncing);
    }

    try {
      // Garante que alterações digitadas no editor foram salvas no SQLite antes do push.
      await Future.wait(
        ref.read(editorSaveCallbacksProvider).toList().map((flush) => flush()),
      );
      final engine = ref.read(syncEngineProvider);
      final report = await engine.sync();
      final config = await engine.loadConfig();
      final conflicts = await engine.loadRecentConflicts();

      if (report == null) {
        state = state.copyWith(
          config: config,
          phase: config.enabled ? SyncPhase.idle : SyncPhase.disabled,
          recentConflicts: conflicts,
        );
        return;
      }

      final summary = report.conflicts.isNotEmpty
          ? 'Sincronizado (${report.conflicts.length} '
              '${report.conflicts.length == 1 ? 'conflito preservado' : 'conflitos preservados'}).'
          : 'Sincronizado: ${report.pushedRecords} enviados, '
              '${report.pulledRecords} recebidos.';

      state = state.copyWith(
        config: config,
        phase: SyncPhase.synced,
        lastReport: report,
        recentConflicts: conflicts,
        statusMessage: summary,
      );
    } on SyncNetworkException catch (e) {
      final config = await ref.read(syncEngineProvider).loadConfig();
      state = state.copyWith(
        config: config,
        phase: e.isOffline ? SyncPhase.offline : SyncPhase.error,
        statusMessage: e.message,
      );
    } catch (e) {
      final config = await ref.read(syncEngineProvider).loadConfig();
      state = state.copyWith(
        config: config,
        phase: SyncPhase.error,
        statusMessage: 'Erro na sincronização: $e',
      );
    } finally {
      _running = false;
    }
  }
}

final syncControllerProvider =
    NotifierProvider<SyncController, SyncUiState>(SyncController.new);
