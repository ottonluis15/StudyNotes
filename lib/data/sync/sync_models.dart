import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

/// Estados visíveis de sincronização exibidos na interface.
enum SyncPhase {
  disabled,
  idle,
  syncing,
  synced,
  offline,
  error,
}

/// Categorias de conflito tratadas pelo resolvedor na Etapa 4B.
enum SyncConflictKind {
  sameBlockConcurrentEdit,
  deleteVsEdit,
  noteMetadataConcurrentEdit,
}

/// Configuração persistida da sincronização opcional (sem credenciais sensíveis).
@immutable
class SyncConfig {
  const SyncConfig({
    this.enabled = false,
    this.supabaseUrl = '',
    this.supabaseAnonKey = '',
    this.deviceId = '',
    this.userId,
    this.userEmail,
    this.lastSyncAtMs = 0,
    this.lastPushAtMs = 0,
    this.lastPullCursorMs = 0,
  });

  final bool enabled;
  final String supabaseUrl;
  final String supabaseAnonKey;
  final String deviceId;
  final String? userId;
  final String? userEmail;
  final int lastSyncAtMs;
  final int lastPushAtMs;
  final int lastPullCursorMs;

  bool get isConfigured =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  bool get isSignedIn => userId != null && userId!.isNotEmpty;

  DateTime? get lastSyncAt => lastSyncAtMs <= 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(lastSyncAtMs, isUtc: true);

  SyncConfig copyWith({
    bool? enabled,
    String? supabaseUrl,
    String? supabaseAnonKey,
    String? deviceId,
    String? userId,
    bool clearUser = false,
    String? userEmail,
    int? lastSyncAtMs,
    int? lastPushAtMs,
    int? lastPullCursorMs,
  }) {
    return SyncConfig(
      enabled: enabled ?? this.enabled,
      supabaseUrl: supabaseUrl ?? this.supabaseUrl,
      supabaseAnonKey: supabaseAnonKey ?? this.supabaseAnonKey,
      deviceId: deviceId ?? this.deviceId,
      userId: clearUser ? null : (userId ?? this.userId),
      userEmail: clearUser ? null : (userEmail ?? this.userEmail),
      lastSyncAtMs: lastSyncAtMs ?? this.lastSyncAtMs,
      lastPushAtMs: lastPushAtMs ?? this.lastPushAtMs,
      lastPullCursorMs: lastPullCursorMs ?? this.lastPullCursorMs,
    );
  }
}

/// Sessão autenticada mantida fora do banco/backup para evitar vazamento de tokens.
@immutable
class SyncSession {
  const SyncSession({
    required this.accessToken,
    required this.refreshToken,
    required this.userId,
    required this.email,
    required this.expiresAtMs,
  });

  final String accessToken;
  final String refreshToken;
  final String userId;
  final String email;
  final int expiresAtMs;

  bool get isExpired =>
      DateTime.now().toUtc().millisecondsSinceEpoch >= expiresAtMs - 30000;

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'user_id': userId,
        'email': email,
        'expires_at_ms': expiresAtMs,
      };

  static SyncSession? fromJson(Map<String, dynamic> json) {
    final access = json['access_token'];
    final refresh = json['refresh_token'];
    final userId = json['user_id'];
    final email = json['email'];
    final expiresAt = json['expires_at_ms'];
    if (access is! String ||
        refresh is! String ||
        userId is! String ||
        email is! String ||
        expiresAt is! int) {
      return null;
    }
    return SyncSession(
      accessToken: access,
      refreshToken: refresh,
      userId: userId,
      email: email,
      expiresAtMs: expiresAt,
    );
  }
}

/// Registro auditável de conflito resolvido automaticamente sem perda de dados.
@immutable
class SyncConflictRecord {
  const SyncConflictRecord({
    required this.kind,
    required this.entityId,
    required this.summary,
    required this.resolvedAtMs,
  });

  final SyncConflictKind kind;
  final String entityId;
  final String summary;
  final int resolvedAtMs;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'entity_id': entityId,
        'summary': summary,
        'resolved_at_ms': resolvedAtMs,
      };

  static SyncConflictRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kindName = raw['kind'];
    final entityId = raw['entity_id'];
    final summary = raw['summary'];
    final resolvedAt = raw['resolved_at_ms'];
    if (kindName is! String ||
        entityId is! String ||
        summary is! String ||
        resolvedAt is! int) {
      return null;
    }
    final kind = SyncConflictKind.values.where((k) => k.name == kindName);
    if (kind.isEmpty) return null;
    return SyncConflictRecord(
      kind: kind.first,
      entityId: entityId,
      summary: summary,
      resolvedAtMs: resolvedAt,
    );
  }

  static String encodeList(List<SyncConflictRecord> items) =>
      jsonEncode(items.map((c) => c.toJson()).toList());

  static List<SyncConflictRecord> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .map(SyncConflictRecord.fromJson)
          .whereType<SyncConflictRecord>()
          .toList();
    } catch (_) {
      return const [];
    }
  }
}

/// Envelope de dados enviados ou recebidos em um ciclo incremental de sync.
@immutable
class SyncChangeBundle {
  const SyncChangeBundle({
    this.subjects = const [],
    this.tags = const [],
    this.mediaAssets = const [],
    this.notes = const [],
    this.noteTags = const [],
    this.noteBlocks = const [],
    this.drawingStrokes = const [],
    this.noteMediaRefs = const [],
    this.serverCursorMs = 0,
  });

  final List<Map<String, dynamic>> subjects;
  final List<Map<String, dynamic>> tags;
  final List<Map<String, dynamic>> mediaAssets;
  final List<Map<String, dynamic>> notes;
  final List<Map<String, dynamic>> noteTags;
  final List<Map<String, dynamic>> noteBlocks;
  final List<Map<String, dynamic>> drawingStrokes;
  final List<Map<String, dynamic>> noteMediaRefs;
  final int serverCursorMs;

  bool get isEmpty =>
      subjects.isEmpty &&
      tags.isEmpty &&
      mediaAssets.isEmpty &&
      notes.isEmpty &&
      noteTags.isEmpty &&
      noteBlocks.isEmpty &&
      drawingStrokes.isEmpty &&
      noteMediaRefs.isEmpty;

  int get totalRecords =>
      subjects.length +
      tags.length +
      mediaAssets.length +
      notes.length +
      noteTags.length +
      noteBlocks.length +
      drawingStrokes.length +
      noteMediaRefs.length;
}

/// Resultado consolidado de uma execução de sincronização.
@immutable
class SyncReport {
  const SyncReport({
    required this.pushedRecords,
    required this.pulledRecords,
    required this.uploadedMedia,
    required this.downloadedMedia,
    required this.reusedMedia,
    required this.conflicts,
    required this.completedAtMs,
  });

  final int pushedRecords;
  final int pulledRecords;
  final int uploadedMedia;
  final int downloadedMedia;
  final int reusedMedia;
  final List<SyncConflictRecord> conflicts;
  final int completedAtMs;
}

/// Exceção específica para falhas de conectividade ou transporte na nuvem.
class SyncNetworkException implements Exception {
  const SyncNetworkException(this.message, {this.isOffline = false});

  final String message;
  final bool isOffline;

  @override
  String toString() => message;
}
