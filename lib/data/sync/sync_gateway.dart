import 'dart:typed_data';

import 'sync_models.dart';

/// Contrato de comunicação remota para autenticação, dados incrementais e mídia.
/// Permite acoplar Supabase REST em produção e servidores simulados nos testes.
abstract class RemoteSyncGateway {
  Future<SyncSession> signInWithPassword({
    required String url,
    required String anonKey,
    required String email,
    required String password,
  });

  Future<SyncSession> signUpWithPassword({
    required String url,
    required String anonKey,
    required String email,
    required String password,
  });

  Future<SyncSession> refreshSession({
    required String url,
    required String anonKey,
    required String refreshToken,
  });

  Future<void> signOut({
    required String url,
    required String anonKey,
    required String accessToken,
  });

  Future<void> pushChanges({
    required SyncConfig config,
    required SyncSession session,
    required SyncChangeBundle bundle,
  });

  Future<SyncChangeBundle> pullChanges({
    required SyncConfig config,
    required SyncSession session,
    required int sinceCursorMs,
  });

  Future<bool> mediaExists({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
  });

  Future<void> uploadMedia({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
    required Uint8List bytes,
    required String mimeType,
  });

  Future<Uint8List> downloadMedia({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
  });
}
