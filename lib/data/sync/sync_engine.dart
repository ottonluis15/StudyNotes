import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../features/editor/application/note_images.dart';
import '../local/database.dart';
import 'conflict_resolution/sync_conflict_resolver.dart';
import 'sync_gateway.dart';
import 'sync_models.dart';
import 'sync_session_store.dart';

/// Motor offline-first de sincronização incremental:
/// - Desativado por padrão (zero chamadas de rede sem ativação explícita).
/// - Pull-antes-do-Push com resolução determinística de conflitos.
/// - Deduplicação de outbox por entidade e deduplicação de mídia por SHA-256.
/// - Retomada segura após quedas de conexão sem perda de alterações locais.
class SyncEngine {
  SyncEngine({
    required this.db,
    required this.images,
    required this.gateway,
    required this.sessionStore,
    this.resolver = const SyncConflictResolver(),
  });

  final AppDatabase db;
  final NoteImages images;
  final RemoteSyncGateway gateway;
  final SyncSessionStore sessionStore;
  final SyncConflictResolver resolver;

  static const Uuid _uuid = Uuid();

  static const _kEnabled = 'sync_enabled';
  static const _kUrl = 'supabase_url';
  static const _kAnonKey = 'supabase_anon_key';
  static const _kDeviceId = 'device_id';
  static const _kUserId = 'sync_user_id';
  static const _kUserEmail = 'sync_user_email';
  static const _kLastSyncAt = 'last_sync_at_ms';
  static const _kLastPushAt = 'last_push_at_ms';
  static const _kLastPullCursor = 'last_pull_cursor_ms';
  static const _kRecentConflicts = 'recent_conflicts_json';

  Future<String> _getState(String key) async {
    final row = await (db.select(db.syncStateTable)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value ?? '';
  }

  Future<void> _setState(String key, String value) async {
    await db.into(db.syncStateTable).insertOnConflictUpdate(
          SyncStateTableCompanion.insert(key: key, value: value),
        );
  }

  /// Garante e retorna o identificador único persistido deste dispositivo.
  Future<String> ensureDeviceId() async {
    final existing = await _getState(_kDeviceId);
    if (existing.isNotEmpty) return existing;
    final generated = _uuid.v4();
    await _setState(_kDeviceId, generated);
    return generated;
  }

  Future<SyncConfig> loadConfig() async {
    final deviceId = await ensureDeviceId();
    final enabled = (await _getState(_kEnabled)) == 'true';
    final url = await _getState(_kUrl);
    final anonKey = await _getState(_kAnonKey);
    final userId = await _getState(_kUserId);
    final userEmail = await _getState(_kUserEmail);
    final lastSyncAt = int.tryParse(await _getState(_kLastSyncAt)) ?? 0;
    final lastPushAt = int.tryParse(await _getState(_kLastPushAt)) ?? 0;
    final lastPullCursor = int.tryParse(await _getState(_kLastPullCursor)) ?? 0;

    return SyncConfig(
      enabled: enabled,
      supabaseUrl: url,
      supabaseAnonKey: anonKey,
      deviceId: deviceId,
      userId: userId.isEmpty ? null : userId,
      userEmail: userEmail.isEmpty ? null : userEmail,
      lastSyncAtMs: lastSyncAt,
      lastPushAtMs: lastPushAt,
      lastPullCursorMs: lastPullCursor,
    );
  }

  Future<List<SyncConflictRecord>> loadRecentConflicts() async {
    return SyncConflictRecord.decodeList(await _getState(_kRecentConflicts));
  }

  Future<void> clearRecentConflicts() async {
    await _setState(_kRecentConflicts, '[]');
  }

  Future<void> saveServerConfig({
    required String supabaseUrl,
    required String supabaseAnonKey,
  }) async {
    await _setState(_kUrl, supabaseUrl.trim());
    await _setState(_kAnonKey, supabaseAnonKey.trim());
  }

  Future<void> setEnabled(bool enabled) async {
    await _setState(_kEnabled, enabled ? 'true' : 'false');
  }

  /// Autentica usuário existente ou cria conta e ativa a sincronização opcional.
  Future<SyncConfig> authenticate({
    required String supabaseUrl,
    required String supabaseAnonKey,
    required String email,
    required String password,
    bool createAccount = false,
  }) async {
    final cleanUrl = supabaseUrl.trim();
    final cleanKey = supabaseAnonKey.trim();
    final cleanEmail = email.trim();
    if (cleanUrl.isEmpty || cleanKey.isEmpty) {
      throw const SyncNetworkException(
        'Informe a URL do projeto e a chave pública (anon key) do Supabase.',
      );
    }
    if (cleanEmail.isEmpty || password.length < 6) {
      throw const SyncNetworkException(
        'Informe um e-mail válido e uma senha com pelo menos 6 caracteres.',
      );
    }

    final session = createAccount
        ? await gateway.signUpWithPassword(
            url: cleanUrl,
            anonKey: cleanKey,
            email: cleanEmail,
            password: password,
          )
        : await gateway.signInWithPassword(
            url: cleanUrl,
            anonKey: cleanKey,
            email: cleanEmail,
            password: password,
          );

    final prevUserId = await _getState(_kUserId);
    await saveServerConfig(supabaseUrl: cleanUrl, supabaseAnonKey: cleanKey);
    await sessionStore.write(session);
    await _setState(_kUserId, session.userId);
    await _setState(_kUserEmail, session.email);
    await _setState(_kEnabled, 'true');

    // Troca de conta reinicia cursores para garantir bootstrap completo.
    if (prevUserId != session.userId) {
      await _setState(_kLastSyncAt, '0');
      await _setState(_kLastPushAt, '0');
      await _setState(_kLastPullCursor, '0');
    }

    return loadConfig();
  }

  /// Encerra sessão na nuvem mantendo 100% dos dados locais intactos.
  Future<SyncConfig> signOut() async {
    final config = await loadConfig();
    final session = await sessionStore.read();
    if (session != null && config.isConfigured) {
      await gateway.signOut(
        url: config.supabaseUrl,
        anonKey: config.supabaseAnonKey,
        accessToken: session.accessToken,
      );
    }
    await sessionStore.clear();
    await _setState(_kEnabled, 'false');
    await _setState(_kUserId, '');
    await _setState(_kUserEmail, '');
    return loadConfig();
  }

  /// Observa a quantidade de mutações locais ainda pendentes na fila `sync_outbox`.
  Stream<int> watchPendingCount() {
    return db
        .customSelect(
          'SELECT COUNT(DISTINCT entity_type || ":" || entity_id) AS n '
          'FROM sync_outbox',
          readsFrom: {db.syncOutboxTable},
        )
        .watchSingle()
        .map((row) => row.read<int>('n'));
  }

  /// Executa um ciclo completo de sincronização (pull -> resolução -> push).
  /// Retorna `null` se a sincronização estiver desativada ou sem sessão.
  Future<SyncReport?> sync() async {
    final config = await loadConfig();
    if (!config.enabled || !config.isConfigured || !config.isSignedIn) {
      return null;
    }

    var session = await sessionStore.read();
    if (session == null) {
      throw const SyncNetworkException(
        'Sessão expirada. Entre novamente na sua conta para sincronizar.',
      );
    }

    try {
      if (session.isExpired) {
        session = await gateway.refreshSession(
          url: config.supabaseUrl,
          anonKey: config.supabaseAnonKey,
          refreshToken: session.refreshToken,
        );
        await sessionStore.write(session);
      }

      // Captura o teto atual da fila antes do ciclo para não descartar edições concorrentes.
      final maxSeqRow = await db
          .customSelect('SELECT COALESCE(MAX(seq_id), 0) AS m FROM sync_outbox')
          .getSingle();
      final maxOutboxSeq = maxSeqRow.read<int>('m');

      // 1. PULL incremental do servidor
      final remoteBundle = await gateway.pullChanges(
        config: config,
        session: session,
        sinceCursorMs: config.lastPullCursorMs,
      );

      // 2. Download de mídias referenciadas (reutilizando arquivos com mesmo SHA-256)
      var downloadedMedia = 0;
      var reusedMedia = 0;
      final mediaStaging = <String, Uint8List>{};
      for (final m in remoteBundle.mediaAssets) {
        final id = m['id'] as String?;
        final remoteKey = m['remote_key'] as String?;
        if (id == null || m['deleted_at'] != null) continue;
        final localFile = await images.file(id);
        if (await localFile.exists() &&
            (await sha256.bind(localFile.openRead()).single).toString() == id) {
          reusedMedia++;
          continue;
        }
        if (remoteKey != null && remoteKey.isNotEmpty) {
          final bytes = await gateway.downloadMedia(
            config: config,
            session: session,
            remoteKey: remoteKey,
          );
          if (sha256.convert(bytes).toString() == id) {
            mediaStaging[id] = bytes;
            downloadedMedia++;
          }
        }
      }

      // Grava mídias baixadas atomicamente antes de registrar metadados no SQLite.
      for (final entry in mediaStaging.entries) {
        final dest = await images.file(entry.key);
        await dest.parent.create(recursive: true);
        final tmp = File('${dest.path}.${_uuid.v4()}.tmp');
        try {
          await tmp.writeAsBytes(entry.value, flush: true);
          await tmp.rename(dest.path);
        } finally {
          if (await tmp.exists()) await tmp.delete();
        }
      }

      // 3. Aplica alterações remotas com resolução determinística de conflitos
      final conflicts = <SyncConflictRecord>[];
      final forcedPushNoteIds = <String>{};
      final forcedPushSubjectIds = <String>{};
      final pulledOnlySubjectIds = <String>{};
      final pulledOnlyTagIds = <String>{};
      final pulledOnlyNoteIds = <String>{};
      final pulledOnlyBlockIds = <String>{};

      if (!remoteBundle.isEmpty) {
        await _applyRemoteBundle(
          remoteBundle: remoteBundle,
          config: config,
          conflicts: conflicts,
          forcedPushNoteIds: forcedPushNoteIds,
          forcedPushSubjectIds: forcedPushSubjectIds,
          pulledOnlySubjectIds: pulledOnlySubjectIds,
          pulledOnlyTagIds: pulledOnlyTagIds,
          pulledOnlyNoteIds: pulledOnlyNoteIds,
          pulledOnlyBlockIds: pulledOnlyBlockIds,
        );
      }

      // 4. Coleta alterações locais (bootstrap na 1ª sync ou incremental + outbox + conflitos)
      final pushBundle = await _collectLocalPushBundle(
        config: config,
        maxOutboxSeq: maxOutboxSeq,
        forcedPushNoteIds: forcedPushNoteIds,
        forcedPushSubjectIds: forcedPushSubjectIds,
        pulledOnlySubjectIds: pulledOnlySubjectIds,
        pulledOnlyTagIds: pulledOnlyTagIds,
        pulledOnlyNoteIds: pulledOnlyNoteIds,
        pulledOnlyBlockIds: pulledOnlyBlockIds,
      );

      // 5. Upload de mídias pendentes com deduplicação por conteúdo (SHA-256)
      var uploadedMedia = 0;
      final syncedMediaPayload = <Map<String, dynamic>>[];
      for (final asset in pushBundle.mediaAssets) {
        final id = asset['id'] as String;
        final remoteKey = '${session.userId}/$id';
        final existsRemotely = await gateway.mediaExists(
          config: config,
          session: session,
          remoteKey: remoteKey,
        );
        if (existsRemotely) {
          reusedMedia++;
        } else {
          final localFile = await images.file(id);
          if (await localFile.exists()) {
            final bytes = await localFile.readAsBytes();
            if (sha256.convert(bytes).toString() == id) {
              await gateway.uploadMedia(
                config: config,
                session: session,
                remoteKey: remoteKey,
                bytes: bytes,
                mimeType: asset['mime_type'] as String? ?? 'image/png',
              );
              uploadedMedia++;
            }
          }
        }
        await (db.update(db.mediaAssetsTable)..where((t) => t.id.equals(id)))
            .write(
          MediaAssetsTableCompanion(
            remoteKey: Value(remoteKey),
            syncStatus: const Value('synced'),
          ),
        );
        syncedMediaPayload.add({
          ...asset,
          'remote_key': remoteKey,
          'sync_status': 'synced',
        });
      }

      final finalPushBundle = SyncChangeBundle(
        subjects: pushBundle.subjects,
        tags: pushBundle.tags,
        mediaAssets: syncedMediaPayload,
        notes: pushBundle.notes,
        noteTags: pushBundle.noteTags,
        noteBlocks: pushBundle.noteBlocks,
        drawingStrokes: pushBundle.drawingStrokes,
        noteMediaRefs: pushBundle.noteMediaRefs,
      );

      if (!finalPushBundle.isEmpty) {
        await gateway.pushChanges(
          config: config,
          session: session,
          bundle: finalPushBundle,
        );
      }

      // 6. Confirma cursores, limpa outbox processado e persiste conflitos recentes
      final completedAtMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final nextPullCursor = remoteBundle.serverCursorMs > config.lastPullCursorMs
          ? remoteBundle.serverCursorMs
          : config.lastPullCursorMs;

      await db.transaction(() async {
        if (maxOutboxSeq > 0) {
          await (db.delete(db.syncOutboxTable)
                ..where((t) => t.seqId.isSmallerOrEqualValue(maxOutboxSeq)))
              .go();
        }
        await _setState(_kLastSyncAt, '$completedAtMs');
        await _setState(_kLastPushAt, '$completedAtMs');
        await _setState(_kLastPullCursor, '$nextPullCursor');

        if (conflicts.isNotEmpty) {
          final previous = await loadRecentConflicts();
          final merged = [...conflicts, ...previous].take(30).toList();
          await _setState(
            _kRecentConflicts,
            SyncConflictRecord.encodeList(merged),
          );
        }
      });

      return SyncReport(
        pushedRecords: finalPushBundle.totalRecords,
        pulledRecords: remoteBundle.totalRecords,
        uploadedMedia: uploadedMedia,
        downloadedMedia: downloadedMedia,
        reusedMedia: reusedMedia,
        conflicts: conflicts,
        completedAtMs: completedAtMs,
      );
    } on SyncNetworkException {
      await _incrementOutboxRetries();
      rethrow;
    } catch (_) {
      await _incrementOutboxRetries();
      rethrow;
    }
  }

  Future<void> _incrementOutboxRetries() async {
    await db.customStatement(
      'UPDATE sync_outbox SET retry_count = retry_count + 1',
    );
  }

  static bool _isInkBlock(Object? type) =>
      type == 'drawing' || type == 'page_ink';

  Future<void> _applyRemoteBundle({
    required SyncChangeBundle remoteBundle,
    required SyncConfig config,
    required List<SyncConflictRecord> conflicts,
    required Set<String> forcedPushNoteIds,
    required Set<String> forcedPushSubjectIds,
    required Set<String> pulledOnlySubjectIds,
    required Set<String> pulledOnlyTagIds,
    required Set<String> pulledOnlyNoteIds,
    required Set<String> pulledOnlyBlockIds,
  }) async {
    final affectedNotes = <String>{};
    final tagIdRemap = <String, String>{};
    final strokesByBlock = <String, List<Map<String, dynamic>>>{};
    for (final s in remoteBundle.drawingStrokes) {
      final blockId = s['block_id'] as String?;
      if (blockId != null) {
        (strokesByBlock[blockId] ??= []).add(s);
      }
    }

    await db.transaction(() async {
      // 1) Subjects
      for (final remote in remoteBundle.subjects) {
        final id = remote['id'] as String;
        final local = await (db.select(db.subjectsTable)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();
        final remoteUpdatedAt = (remote['updated_at'] as num).toInt();
        final remoteDevice = remote['updated_by_device'] as String? ?? '';
        if (resolver.shouldApplyRemoteEntity(
          localUpdatedAt: local?.updatedAt,
          remoteUpdatedAt: remoteUpdatedAt,
          localDeviceId: config.deviceId,
          remoteDeviceId: remoteDevice,
        )) {
          await db.into(db.subjectsTable).insertOnConflictUpdate(
                SubjectsTableCompanion.insert(
                  id: id,
                  name: remote['name'] as String,
                  colorHex: remote['color_hex'] as String,
                  iconKey: remote['icon_key'] as String,
                  sortOrder: remote['sort_order'] as String,
                  isArchived: Value(remote['is_archived'] == true ||
                      remote['is_archived'] == 1),
                  createdAt: (remote['created_at'] as num).toInt(),
                  updatedAt: remoteUpdatedAt,
                  deletedAt: Value((remote['deleted_at'] as num?)?.toInt()),
                  deleteBatchId: Value(remote['delete_batch_id'] as String?),
                ),
              );
          pulledOnlySubjectIds.add(id);
        }
      }

      // 2) Tags (protege índice único case-insensitive de nomes ativos)
      for (final remote in remoteBundle.tags) {
        final id = remote['id'] as String;
        final name = remote['name'] as String;
        final remoteUpdatedAt = (remote['updated_at'] as num).toInt();
        final remoteDeletedAt = (remote['deleted_at'] as num?)?.toInt();
        final remoteDevice = remote['updated_by_device'] as String? ?? '';

        final local = await (db.select(db.tagsTable)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();

        if (local == null && remoteDeletedAt == null) {
          final colliding = await db.customSelect(
            'SELECT id FROM tags WHERE name = ? COLLATE NOCASE '
            'AND deleted_at IS NULL LIMIT 1',
            variables: [Variable.withString(name)],
          ).getSingleOrNull();
          if (colliding != null) {
            tagIdRemap[id] = colliding.read<String>('id');
            continue;
          }
        }

        if (resolver.shouldApplyRemoteEntity(
          localUpdatedAt: local?.updatedAt,
          remoteUpdatedAt: remoteUpdatedAt,
          localDeviceId: config.deviceId,
          remoteDeviceId: remoteDevice,
        )) {
          await db.into(db.tagsTable).insertOnConflictUpdate(
                TagsTableCompanion.insert(
                  id: id,
                  name: name,
                  colorHex: remote['color_hex'] as String,
                  createdAt: (remote['created_at'] as num).toInt(),
                  updatedAt: remoteUpdatedAt,
                  deletedAt: Value(remoteDeletedAt),
                ),
              );
          pulledOnlyTagIds.add(id);
        }
      }

      // 3) Media assets
      for (final remote in remoteBundle.mediaAssets) {
        final id = remote['id'] as String;
        await db.into(db.mediaAssetsTable).insert(
              MediaAssetsTableCompanion.insert(
                id: id,
                sha256: remote['sha256'] as String? ?? id,
                mimeType: remote['mime_type'] as String? ?? 'image/png',
                originalName: Value(remote['original_name'] as String?),
                localRelPath: remote['local_rel_path'] as String? ?? 'media/$id',
                thumbRelPath: Value(remote['thumb_rel_path'] as String?),
                byteSize: (remote['byte_size'] as num).toInt(),
                widthPx: Value((remote['width_px'] as num?)?.toInt()),
                heightPx: Value((remote['height_px'] as num?)?.toInt()),
                remoteKey: Value(remote['remote_key'] as String?),
                syncStatus: const Value('synced'),
                createdAt: (remote['created_at'] as num).toInt(),
                deletedAt: Value((remote['deleted_at'] as num?)?.toInt()),
              ),
              mode: InsertMode.insertOrReplace,
            );
      }

      // 4) Notes (com resolução de exclusão vs. edição simultânea)
      for (final remote in remoteBundle.notes) {
        final id = remote['id'] as String;
        final subjectId = remote['subject_id'] as String;
        final subjectExists = await (db.select(db.subjectsTable)
              ..where((t) => t.id.equals(subjectId)))
            .getSingleOrNull();
        if (subjectExists == null) continue;

        final local = await (db.select(db.notesTable)
              ..where((t) => t.id.equals(id)))
            .getSingleOrNull();

        final result = resolver.resolveNote(
          local: local,
          remote: remote,
          lastSyncAtMs: config.lastSyncAtMs,
          localDeviceId: config.deviceId,
        );
        if (result.conflict != null) conflicts.add(result.conflict!);

        switch (result.decision) {
          case NoteMergeDecision.keepLocal:
            forcedPushNoteIds.add(id);
          case NoteMergeDecision.applyRemote:
            await _upsertNoteFromRemote(remote);
            affectedNotes.add(id);
            pulledOnlyNoteIds.add(id);
          case NoteMergeDecision.reviveWithRemoteEdits:
            final now = DateTime.now().toUtc().millisecondsSinceEpoch;
            if (subjectExists.deletedAt != null) {
              await (db.update(db.subjectsTable)
                    ..where((t) => t.id.equals(subjectId)))
                  .write(
                SubjectsTableCompanion(
                  deletedAt: const Value(null),
                  deleteBatchId: const Value(null),
                  updatedAt: Value(now),
                ),
              );
              forcedPushSubjectIds.add(subjectId);
            }
            await _upsertNoteFromRemote({
              ...remote,
              'deleted_at': null,
              'delete_batch_id': null,
              'updated_at': now,
            });
            affectedNotes.add(id);
            forcedPushNoteIds.add(id);
          case NoteMergeDecision.keepRecoverableCopyAndApplyRemoteDelete:
            // Cria cópia independente e ativa com as edições locais antes de aplicar o soft-delete.
            final copyId = await _cloneLocalNoteAsConflictCopy(local!);
            if (subjectExists.deletedAt != null) {
              final now = DateTime.now().toUtc().millisecondsSinceEpoch;
              await (db.update(db.subjectsTable)
                    ..where((t) => t.id.equals(subjectId)))
                  .write(
                SubjectsTableCompanion(
                  deletedAt: const Value(null),
                  deleteBatchId: const Value(null),
                  updatedAt: Value(now),
                ),
              );
              forcedPushSubjectIds.add(subjectId);
            }
            await _upsertNoteFromRemote(remote);
            affectedNotes.add(id);
            affectedNotes.add(copyId);
            pulledOnlyNoteIds.add(id);
            forcedPushNoteIds.add(copyId);
        }
      }

      // 5) Note-Tags
      for (final remote in remoteBundle.noteTags) {
        final noteId = remote['note_id'] as String;
        final rawTagId = remote['tag_id'] as String;
        final tagId = tagIdRemap[rawTagId] ?? rawTagId;
        final noteExists = await (db.select(db.notesTable)
              ..where((t) => t.id.equals(noteId)))
            .getSingleOrNull();
        final tagExists = await (db.select(db.tagsTable)
              ..where((t) => t.id.equals(tagId)))
            .getSingleOrNull();
        if (noteExists == null || tagExists == null) continue;

        await db.into(db.noteTagsTable).insertOnConflictUpdate(
              NoteTagsTableCompanion.insert(
                noteId: noteId,
                tagId: tagId,
                createdAt: (remote['created_at'] as num).toInt(),
                deletedAt: Value((remote['deleted_at'] as num?)?.toInt()),
              ),
            );
        affectedNotes.add(noteId);
      }

      // 6) Note Blocks (mesclagem automática por bloco + preservação de ambas as versões)
      for (final remote in remoteBundle.noteBlocks) {
        final blockId = remote['id'] as String;
        final noteId = remote['note_id'] as String;
        final noteExists = await (db.select(db.notesTable)
              ..where((t) => t.id.equals(noteId)))
            .getSingleOrNull();
        if (noteExists == null) continue;

        final local = await (db.select(db.noteBlocksTable)
              ..where((t) => t.id.equals(blockId)))
            .getSingleOrNull();

        final nextOrderKey = local == null
            ? null
            : await _findNextOrderKey(noteId, local.orderKey);

        final result = resolver.resolveBlock(
          local: local,
          remote: remote,
          lastSyncAtMs: config.lastSyncAtMs,
          localDeviceId: config.deviceId,
          nextOrderKey: nextOrderKey,
        );
        if (result.conflict != null) conflicts.add(result.conflict!);

        switch (result.decision) {
          case BlockMergeDecision.keepLocal:
            forcedPushNoteIds.add(noteId);
          case BlockMergeDecision.applyRemote:
            await _upsertBlockFromRemote(remote);
            if (_isInkBlock(remote['type'])) {
              await _replaceBlockStrokesFromRemote(
                blockId,
                strokesByBlock[blockId] ?? const [],
              );
            }
            affectedNotes.add(noteId);
            pulledOnlyBlockIds.add(blockId);
          case BlockMergeDecision.preserveEditOverDelete:
            final now = DateTime.now().toUtc().millisecondsSinceEpoch;
            if (result.winnerFromRemote) {
              await _upsertBlockFromRemote({
                ...remote,
                'deleted_at': null,
                'updated_at': now,
                'version': ((remote['version'] as num?)?.toInt() ?? 1) + 1,
              });
              if (_isInkBlock(remote['type'])) {
                await _replaceBlockStrokesFromRemote(
                  blockId,
                  strokesByBlock[blockId] ?? const [],
                );
              }
            } else {
              await (db.update(db.noteBlocksTable)
                    ..where((t) => t.id.equals(blockId)))
                  .write(
                NoteBlocksTableCompanion(
                  deletedAt: const Value(null),
                  updatedAt: Value(now),
                  version: Value((local?.version ?? 1) + 1),
                ),
              );
            }
            affectedNotes.add(noteId);
            forcedPushNoteIds.add(noteId);
          case BlockMergeDecision.preserveBothVersions:
            final preserved = result.preservedBlock!;
            final preservedId = preserved['id'] as String;
            final now = DateTime.now().toUtc().millisecondsSinceEpoch;
            final nextVersion = ((local?.version ?? 1) >
                        ((remote['version'] as num?)?.toInt() ?? 1)
                    ? (local?.version ?? 1)
                    : ((remote['version'] as num?)?.toInt() ?? 1)) +
                1;

            if (result.winnerFromRemote) {
              // Antes de sobrescrever o bloco local, preserva os traços locais na cópia se for desenho.
              if (_isInkBlock(local!.type)) {
                await _upsertBlockFromRemote(preserved);
                await _cloneLocalStrokesToBlock(blockId, preservedId, now);
              } else {
                await _upsertBlockFromRemote(preserved);
              }
              await _upsertBlockFromRemote({
                ...remote,
                'version': nextVersion,
                'updated_at': now,
              });
              if (_isInkBlock(remote['type'])) {
                await _replaceBlockStrokesFromRemote(
                  blockId,
                  strokesByBlock[blockId] ?? const [],
                );
              }
            } else {
              // Mantém bloco local como vencedor e cria bloco irmão com a versão remota.
              await (db.update(db.noteBlocksTable)
                    ..where((t) => t.id.equals(blockId)))
                  .write(
                NoteBlocksTableCompanion(
                  version: Value(nextVersion),
                  updatedAt: Value(now),
                ),
              );
              await _upsertBlockFromRemote(preserved);
              if (_isInkBlock(preserved['type'])) {
                await _insertRemappedRemoteStrokes(
                  preservedId,
                  strokesByBlock[blockId],
                  now,
                );
              }
            }
            affectedNotes.add(noteId);
            forcedPushNoteIds.add(noteId);
        }
      }

      // 7) Referências de mídia e atualização de prévia + FTS5 das notas afetadas
      for (final ref in remoteBundle.noteMediaRefs) {
        final noteId = ref['note_id'] as String;
        final mediaId = ref['media_id'] as String;
        final noteExists = await (db.select(db.notesTable)
              ..where((t) => t.id.equals(noteId)))
            .getSingleOrNull();
        final mediaExists = await (db.select(db.mediaAssetsTable)
              ..where((t) => t.id.equals(mediaId)))
            .getSingleOrNull();
        if (noteExists == null || mediaExists == null) continue;
        await db.into(db.noteMediaRefsTable).insert(
              NoteMediaRefsTableCompanion.insert(
                noteId: noteId,
                mediaId: mediaId,
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }

      for (final noteId in affectedNotes) {
        await _refreshNoteDerivedFieldsAndFts(noteId);
      }

      db.markTablesUpdated([
        db.subjectsTable,
        db.tagsTable,
        db.mediaAssetsTable,
        db.notesTable,
        db.noteTagsTable,
        db.noteBlocksTable,
        db.drawingStrokesTable,
        db.noteMediaRefsTable,
      ]);
    });
  }

  Future<void> _upsertNoteFromRemote(Map<String, dynamic> remote) async {
    await db.into(db.notesTable).insertOnConflictUpdate(
          NotesTableCompanion.insert(
            id: remote['id'] as String,
            subjectId: remote['subject_id'] as String,
            title: Value(remote['title'] as String? ?? 'Sem título'),
            previewText: Value(remote['preview_text'] as String? ?? ''),
            hasDrawings: Value(
              remote['has_drawings'] == true || remote['has_drawings'] == 1,
            ),
            hasMedia: Value(
              remote['has_media'] == true || remote['has_media'] == 1,
            ),
            isPinned: Value(
              remote['is_pinned'] == true || remote['is_pinned'] == 1,
            ),
            createdAt: (remote['created_at'] as num).toInt(),
            updatedAt: (remote['updated_at'] as num).toInt(),
            deletedAt: Value((remote['deleted_at'] as num?)?.toInt()),
            deleteBatchId: Value(remote['delete_batch_id'] as String?),
          ),
        );
  }

  Future<void> _upsertBlockFromRemote(Map<String, dynamic> remote) async {
    final mediaId = remote['media_id'] as String?;
    String? safeMediaId;
    if (mediaId != null) {
      final exists = await (db.select(db.mediaAssetsTable)
            ..where((t) => t.id.equals(mediaId)))
          .getSingleOrNull();
      if (exists != null) safeMediaId = mediaId;
    }

    await db.into(db.noteBlocksTable).insertOnConflictUpdate(
          NoteBlocksTableCompanion.insert(
            id: remote['id'] as String,
            noteId: remote['note_id'] as String,
            parentBlockId: Value(remote['parent_block_id'] as String?),
            type: remote['type'] as String,
            orderKey: remote['order_key'] as String,
            contentJson: remote['content_json'] as String,
            plainText: Value(remote['plain_text'] as String? ?? ''),
            mediaId: Value(safeMediaId),
            version: Value((remote['version'] as num?)?.toInt() ?? 1),
            updatedAt: (remote['updated_at'] as num).toInt(),
            deletedAt: Value((remote['deleted_at'] as num?)?.toInt()),
          ),
        );
  }

  Future<void> _replaceBlockStrokesFromRemote(
    String blockId,
    List<Map<String, dynamic>>? strokes,
  ) async {
    if (strokes == null) return;
    await (db.delete(db.drawingStrokesTable)
          ..where((t) => t.blockId.equals(blockId)))
        .go();
    for (final s in strokes) {
      final pointsB64 = s['points_b64'] as String?;
      if (pointsB64 == null) continue;
      await db.into(db.drawingStrokesTable).insertOnConflictUpdate(
            DrawingStrokesTableCompanion.insert(
              id: s['id'] as String,
              blockId: blockId,
              zIndex: (s['z_index'] as num).toInt(),
              toolType: s['tool_type'] as String,
              colorArgb: (s['color_argb'] as num).toInt(),
              baseWidth: (s['base_width'] as num).toDouble(),
              opacity: (s['opacity'] as num).toDouble(),
              minX: (s['min_x'] as num).toDouble(),
              minY: (s['min_y'] as num).toDouble(),
              maxX: (s['max_x'] as num).toDouble(),
              maxY: (s['max_y'] as num).toDouble(),
              pointCount: (s['point_count'] as num).toInt(),
              pointsBlob: base64Decode(pointsB64),
              createdAt: (s['created_at'] as num).toInt(),
              updatedAt: (s['updated_at'] as num).toInt(),
              deletedAt: Value((s['deleted_at'] as num?)?.toInt()),
            ),
          );
    }
  }

  Future<void> _cloneLocalStrokesToBlock(
    String fromBlockId,
    String toBlockId,
    int now,
  ) async {
    await db.customStatement(
      '''
      INSERT INTO drawing_strokes
        (id, block_id, z_index, tool_type, color_argb, base_width, opacity,
         min_x, min_y, max_x, max_y, point_count, points_blob, created_at, updated_at)
      SELECT ? || substr(id, length(block_id) + 1), ?, z_index, tool_type,
             color_argb, base_width, opacity, min_x, min_y, max_x, max_y,
             point_count, points_blob, ?, ?
      FROM drawing_strokes WHERE block_id = ? AND deleted_at IS NULL
      ''',
      [toBlockId, toBlockId, now, now, fromBlockId],
    );
  }

  Future<void> _insertRemappedRemoteStrokes(
    String newBlockId,
    List<Map<String, dynamic>>? strokes,
    int now,
  ) async {
    if (strokes == null) return;
    for (final s in strokes) {
      final pointsB64 = s['points_b64'] as String?;
      final oldId = s['id'] as String?;
      final oldBlockId = s['block_id'] as String?;
      if (pointsB64 == null || oldId == null || oldBlockId == null) continue;
      final suffix = oldId.startsWith('$oldBlockId:')
          ? oldId.substring(oldBlockId.length)
          : ':${_uuid.v7()}';
      await db.into(db.drawingStrokesTable).insertOnConflictUpdate(
            DrawingStrokesTableCompanion.insert(
              id: '$newBlockId$suffix',
              blockId: newBlockId,
              zIndex: (s['z_index'] as num).toInt(),
              toolType: s['tool_type'] as String,
              colorArgb: (s['color_argb'] as num).toInt(),
              baseWidth: (s['base_width'] as num).toDouble(),
              opacity: (s['opacity'] as num).toDouble(),
              minX: (s['min_x'] as num).toDouble(),
              minY: (s['min_y'] as num).toDouble(),
              maxX: (s['max_x'] as num).toDouble(),
              maxY: (s['max_y'] as num).toDouble(),
              pointCount: (s['point_count'] as num).toInt(),
              pointsBlob: base64Decode(pointsB64),
              createdAt: now,
              updatedAt: now,
              deletedAt: const Value(null),
            ),
          );
    }
  }

  Future<String?> _findNextOrderKey(String noteId, String currentKey) async {
    final next = await (db.select(db.noteBlocksTable)
          ..where(
            (t) =>
                t.noteId.equals(noteId) &
                t.deletedAt.isNull() &
                t.orderKey.isBiggerThanValue(currentKey),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.orderKey)])
          ..limit(1))
        .getSingleOrNull();
    return next?.orderKey;
  }

  Future<String> _cloneLocalNoteAsConflictCopy(NoteRow src) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final copyId = _uuid.v7();
    await db.into(db.notesTable).insert(
          NotesTableCompanion.insert(
            id: copyId,
            subjectId: src.subjectId,
            title: Value('${src.title} (cópia de conflito)'),
            previewText: Value(src.previewText),
            hasDrawings: Value(src.hasDrawings),
            hasMedia: Value(src.hasMedia),
            isPinned: const Value(false),
            createdAt: now,
            updatedAt: now,
          ),
        );

    final blocks = await (db.select(db.noteBlocksTable)
          ..where((t) => t.noteId.equals(src.id) & t.deletedAt.isNull())
          ..orderBy([(t) => OrderingTerm.asc(t.orderKey)]))
        .get();
    final idMap = {for (final b in blocks) b.id: _uuid.v7()};
    for (final b in blocks) {
      await db.into(db.noteBlocksTable).insert(
            NoteBlocksTableCompanion.insert(
              id: idMap[b.id]!,
              noteId: copyId,
              parentBlockId: Value(
                b.parentBlockId == null ? null : idMap[b.parentBlockId],
              ),
              type: b.type,
              orderKey: b.orderKey,
              contentJson: b.contentJson,
              plainText: Value(b.plainText),
              mediaId: Value(b.mediaId),
              updatedAt: now,
            ),
          );
      if (_isInkBlock(b.type)) {
        await _cloneLocalStrokesToBlock(b.id, idMap[b.id]!, now);
      }
      if (b.mediaId != null) {
        await db.into(db.noteMediaRefsTable).insert(
              NoteMediaRefsTableCompanion.insert(
                noteId: copyId,
                mediaId: b.mediaId!,
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }
    }

    final links = await (db.select(db.noteTagsTable)
          ..where((t) => t.noteId.equals(src.id) & t.deletedAt.isNull()))
        .get();
    for (final link in links) {
      await db.into(db.noteTagsTable).insert(
            NoteTagsTableCompanion.insert(
              noteId: copyId,
              tagId: link.tagId,
              createdAt: now,
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
    return copyId;
  }

  Future<void> _refreshNoteDerivedFieldsAndFts(String noteId) async {
    final note = await (db.select(db.notesTable)
          ..where((t) => t.id.equals(noteId)))
        .getSingleOrNull();
    if (note == null) return;
    if (note.deletedAt != null) {
      await db.removeNoteFromFts(noteId);
      return;
    }

    final blocks = await (db.select(db.noteBlocksTable)
          ..where((t) => t.noteId.equals(noteId) & t.deletedAt.isNull())
          ..orderBy([(t) => OrderingTerm.asc(t.orderKey)]))
        .get();
    final preview = blocks
        .map((b) => b.plainText.trim())
        .where((s) => s.isNotEmpty)
        .take(4)
        .join(' ')
        .trim();
    final clipped =
        preview.length > 200 ? '${preview.substring(0, 200)}…' : preview;

    await (db.update(db.notesTable)..where((t) => t.id.equals(noteId))).write(
      NotesTableCompanion(
        previewText: Value(clipped),
        hasDrawings: Value(blocks.any((b) => _isInkBlock(b.type))),
        hasMedia: Value(
          blocks.any((b) => b.mediaId != null || b.type == 'video'),
        ),
      ),
    );
    await db.reindexNoteFts(noteId);
  }

  Future<SyncChangeBundle> _collectLocalPushBundle({
    required SyncConfig config,
    required int maxOutboxSeq,
    required Set<String> forcedPushNoteIds,
    required Set<String> forcedPushSubjectIds,
    required Set<String> pulledOnlySubjectIds,
    required Set<String> pulledOnlyTagIds,
    required Set<String> pulledOnlyNoteIds,
    required Set<String> pulledOnlyBlockIds,
  }) async {
    final isBootstrap = config.lastPushAtMs == 0;
    final since = config.lastPushAtMs;
    final outboxRows = maxOutboxSeq == 0
        ? const <SyncOutboxRow>[]
        : await (db.select(db.syncOutboxTable)
              ..where((t) => t.seqId.isSmallerOrEqualValue(maxOutboxSeq)))
            .get();

    final outboxSubjects = <String>{...forcedPushSubjectIds};
    final outboxTags = <String>{};
    final outboxNotes = <String>{...forcedPushNoteIds};
    final outboxNoteTags = <String>{...forcedPushNoteIds};

    for (final row in outboxRows) {
      switch (row.entityType) {
        case 'subject':
          outboxSubjects.add(row.entityId);
        case 'tag':
          outboxTags.add(row.entityId);
        case 'note':
          outboxNotes.add(row.entityId);
        case 'note_blocks':
          outboxNotes.add(row.entityId);
        case 'note_tags':
          outboxNotes.add(row.entityId);
          outboxNoteTags.add(row.entityId);
      }
    }

    final rawSubjects = isBootstrap
        ? await db.select(db.subjectsTable).get()
        : await (db.select(db.subjectsTable)
              ..where(
                (t) =>
                    t.updatedAt.isBiggerThanValue(since) |
                    t.id.isIn(outboxSubjects),
              ))
            .get();
    final subjectRows = rawSubjects
        .where(
          (s) =>
              forcedPushSubjectIds.contains(s.id) ||
              !pulledOnlySubjectIds.contains(s.id),
        )
        .toList();

    final rawTags = isBootstrap
        ? await db.select(db.tagsTable).get()
        : await (db.select(db.tagsTable)
              ..where(
                (t) =>
                    t.updatedAt.isBiggerThanValue(since) |
                    t.id.isIn(outboxTags),
              ))
            .get();
    final tagRows =
        rawTags.where((t) => !pulledOnlyTagIds.contains(t.id)).toList();

    final mediaRows = await (db.select(db.mediaAssetsTable)
          ..where((t) => t.syncStatus.isNotValue('synced')))
        .get();

    final rawNotes = isBootstrap
        ? await db.select(db.notesTable).get()
        : await (db.select(db.notesTable)
              ..where(
                (t) =>
                    t.updatedAt.isBiggerThanValue(since) |
                    t.id.isIn(outboxNotes),
              ))
            .get();
    final noteRows = rawNotes
        .where(
          (n) =>
              forcedPushNoteIds.contains(n.id) ||
              !pulledOnlyNoteIds.contains(n.id),
        )
        .toList();

    final noteIdsForBlocks = {
      ...forcedPushNoteIds,
      ...noteRows.map((n) => n.id),
    };
    final noteIdsForTagsAndRefs = {
      ...noteIdsForBlocks,
      ...outboxNoteTags,
    };

    // Garante integridade de FK: se uma nota será enviada, inclui sua matéria caso necessário.
    final subjectMap = {for (final s in subjectRows) s.id: s};
    for (final n in noteRows) {
      if (!subjectMap.containsKey(n.subjectId) &&
          !pulledOnlySubjectIds.contains(n.subjectId)) {
        final s = await (db.select(db.subjectsTable)
              ..where((t) => t.id.equals(n.subjectId)))
            .getSingleOrNull();
        if (s != null) subjectMap[s.id] = s;
      }
    }

    final rawBlocks = isBootstrap
        ? await db.select(db.noteBlocksTable).get()
        : await (db.select(db.noteBlocksTable)
              ..where(
                (t) =>
                    t.updatedAt.isBiggerThanValue(since) |
                    t.noteId.isIn(forcedPushNoteIds),
              ))
            .get();
    final blockRows = rawBlocks
        .where((b) => !pulledOnlyBlockIds.contains(b.id))
        .toList();

    final drawingBlockIds = blockRows
        .where((b) => _isInkBlock(b.type))
        .map((b) => b.id)
        .toSet();
    final strokeRows = isBootstrap
        ? await db.select(db.drawingStrokesTable).get()
        : drawingBlockIds.isEmpty
            ? const <DrawingStrokeRow>[]
            : await (db.select(db.drawingStrokesTable)
                  ..where((t) => t.blockId.isIn(drawingBlockIds)))
                .get();

    final noteTagRows = isBootstrap
        ? await db.select(db.noteTagsTable).get()
        : noteIdsForTagsAndRefs.isEmpty
            ? const <NoteTagRow>[]
            : await (db.select(db.noteTagsTable)
                  ..where((t) => t.noteId.isIn(noteIdsForTagsAndRefs)))
                .get();

    final mediaRefRows = isBootstrap
        ? await db.select(db.noteMediaRefsTable).get()
        : noteIdsForTagsAndRefs.isEmpty
            ? const <NoteMediaRefRow>[]
            : await (db.select(db.noteMediaRefsTable)
                  ..where((t) => t.noteId.isIn(noteIdsForTagsAndRefs)))
                .get();

    final deviceId = config.deviceId;
    return SyncChangeBundle(
      subjects: [
        for (final s in subjectMap.values)
          {
            'id': s.id,
            'name': s.name,
            'color_hex': s.colorHex,
            'icon_key': s.iconKey,
            'sort_order': s.sortOrder,
            'is_archived': s.isArchived,
            'created_at': s.createdAt,
            'updated_at': s.updatedAt,
            'deleted_at': s.deletedAt,
            'delete_batch_id': s.deleteBatchId,
            'updated_by_device': deviceId,
          },
      ],
      tags: [
        for (final t in tagRows)
          {
            'id': t.id,
            'name': t.name,
            'color_hex': t.colorHex,
            'created_at': t.createdAt,
            'updated_at': t.updatedAt,
            'deleted_at': t.deletedAt,
            'updated_by_device': deviceId,
          },
      ],
      mediaAssets: [
        for (final m in mediaRows)
          {
            'id': m.id,
            'sha256': m.sha256,
            'mime_type': m.mimeType,
            'original_name': m.originalName,
            'local_rel_path': m.localRelPath,
            'thumb_rel_path': m.thumbRelPath,
            'byte_size': m.byteSize,
            'width_px': m.widthPx,
            'height_px': m.heightPx,
            'remote_key': m.remoteKey,
            'sync_status': m.syncStatus,
            'created_at': m.createdAt,
            'deleted_at': m.deletedAt,
            'updated_by_device': deviceId,
          },
      ],
      notes: [
        for (final n in noteRows)
          {
            'id': n.id,
            'subject_id': n.subjectId,
            'title': n.title,
            'preview_text': n.previewText,
            'has_drawings': n.hasDrawings,
            'has_media': n.hasMedia,
            'is_pinned': n.isPinned,
            'created_at': n.createdAt,
            'updated_at': n.updatedAt,
            'deleted_at': n.deletedAt,
            'delete_batch_id': n.deleteBatchId,
            'updated_by_device': deviceId,
          },
      ],
      noteTags: [
        for (final nt in noteTagRows)
          {
            'note_id': nt.noteId,
            'tag_id': nt.tagId,
            'created_at': nt.createdAt,
            'deleted_at': nt.deletedAt,
            'updated_by_device': deviceId,
          },
      ],
      noteBlocks: [
        for (final b in blockRows)
          {
            'id': b.id,
            'note_id': b.noteId,
            'parent_block_id': b.parentBlockId,
            'type': b.type,
            'order_key': b.orderKey,
            'content_json': b.contentJson,
            'plain_text': b.plainText,
            'media_id': b.mediaId,
            'version': b.version,
            'updated_at': b.updatedAt,
            'deleted_at': b.deletedAt,
            'updated_by_device': deviceId,
          },
      ],
      drawingStrokes: [
        for (final s in strokeRows)
          {
            'id': s.id,
            'block_id': s.blockId,
            'z_index': s.zIndex,
            'tool_type': s.toolType,
            'color_argb': s.colorArgb,
            'base_width': s.baseWidth,
            'opacity': s.opacity,
            'min_x': s.minX,
            'min_y': s.minY,
            'max_x': s.maxX,
            'max_y': s.maxY,
            'point_count': s.pointCount,
            'points_b64': base64Encode(s.pointsBlob),
            'created_at': s.createdAt,
            'updated_at': s.updatedAt,
            'deleted_at': s.deletedAt,
            'updated_by_device': deviceId,
          },
      ],
      noteMediaRefs: [
        for (final r in mediaRefRows)
          {
            'note_id': r.noteId,
            'media_id': r.mediaId,
          },
      ],
    );
  }
}
