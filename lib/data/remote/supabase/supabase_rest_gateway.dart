import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../sync/sync_gateway.dart';
import '../../sync/sync_models.dart';

/// Gateway HTTPS direto para a API REST do Supabase (GoTrue Auth, PostgREST e
/// Storage) usando `dart:io` `HttpClient` sem dependências adicionais.
class SupabaseRestGateway implements RemoteSyncGateway {
  SupabaseRestGateway({
    HttpClient? client,
    this.timeout = const Duration(seconds: 20),
    this.storageBucket = 'study-media',
  }) : _client = client ?? HttpClient();

  final HttpClient _client;
  final Duration timeout;
  final String storageBucket;

  String _base(String url) => url.trim().replaceFirst(RegExp(r'/+$'), '');

  @override
  Future<SyncSession> signInWithPassword({
    required String url,
    required String anonKey,
    required String email,
    required String password,
  }) async {
    final uri = Uri.parse('${_base(url)}/auth/v1/token?grant_type=password');
    final data = await _jsonRequest(
      method: 'POST',
      uri: uri,
      headers: {
        'apikey': anonKey,
        'Content-Type': 'application/json',
      },
      body: {'email': email.trim(), 'password': password},
    );
    return _parseAuthSession(data, fallbackEmail: email.trim());
  }

  @override
  Future<SyncSession> signUpWithPassword({
    required String url,
    required String anonKey,
    required String email,
    required String password,
  }) async {
    final uri = Uri.parse('${_base(url)}/auth/v1/signup');
    final data = await _jsonRequest(
      method: 'POST',
      uri: uri,
      headers: {
        'apikey': anonKey,
        'Content-Type': 'application/json',
      },
      body: {'email': email.trim(), 'password': password},
    );
    return _parseAuthSession(data, fallbackEmail: email.trim());
  }

  @override
  Future<SyncSession> refreshSession({
    required String url,
    required String anonKey,
    required String refreshToken,
  }) async {
    final uri =
        Uri.parse('${_base(url)}/auth/v1/token?grant_type=refresh_token');
    final data = await _jsonRequest(
      method: 'POST',
      uri: uri,
      headers: {
        'apikey': anonKey,
        'Content-Type': 'application/json',
      },
      body: {'refresh_token': refreshToken},
    );
    return _parseAuthSession(data, fallbackEmail: '');
  }

  @override
  Future<void> signOut({
    required String url,
    required String anonKey,
    required String accessToken,
  }) async {
    final uri = Uri.parse('${_base(url)}/auth/v1/logout');
    try {
      await _rawRequest(
        method: 'POST',
        uri: uri,
        headers: {
          'apikey': anonKey,
          'Authorization': 'Bearer $accessToken',
        },
      );
    } on SyncNetworkException {
      // Logout local prossegue mesmo sem conexão.
    }
  }

  @override
  Future<void> pushChanges({
    required SyncConfig config,
    required SyncSession session,
    required SyncChangeBundle bundle,
  }) async {
    final base = _base(config.supabaseUrl);
    final headers = _authHeaders(config.supabaseAnonKey, session.accessToken)
      ..['Content-Type'] = 'application/json'
      ..['Prefer'] = 'resolution=merge-duplicates,return=minimal';

    Future<void> upsert(
      String table,
      String conflictCols,
      List<Map<String, dynamic>> rows,
    ) async {
      if (rows.isEmpty) return;
      final payload = [
        for (final row in rows)
          {
            ...row,
            'user_id': session.userId,
          },
      ];
      await _rawRequest(
        method: 'POST',
        uri: Uri.parse('$base/rest/v1/$table?on_conflict=$conflictCols'),
        headers: headers,
        bodyBytes: utf8.encode(jsonEncode(payload)),
      );
    }

    await upsert('subjects', 'id', bundle.subjects);
    await upsert('tags', 'id', bundle.tags);
    await upsert('media_assets', 'user_id,id', bundle.mediaAssets);
    await upsert('notes', 'id', bundle.notes);
    await upsert('note_tags', 'note_id,tag_id', bundle.noteTags);
    await upsert('note_blocks', 'id', bundle.noteBlocks);
    await upsert('drawing_strokes', 'id', bundle.drawingStrokes);
    await upsert('note_media_refs', 'note_id,media_id', bundle.noteMediaRefs);
  }

  @override
  Future<SyncChangeBundle> pullChanges({
    required SyncConfig config,
    required SyncSession session,
    required int sinceCursorMs,
  }) async {
    final base = _base(config.supabaseUrl);
    final headers = _authHeaders(config.supabaseAnonKey, session.accessToken);
    var maxCursor = sinceCursorMs;

    Future<List<Map<String, dynamic>>> fetchTable(String table) async {
      final uri = Uri.parse(
        '$base/rest/v1/$table?server_updated_at=gt.$sinceCursorMs'
        '&order=server_updated_at.asc',
      );
      final response = await _rawRequest(
        method: 'GET',
        uri: uri,
        headers: headers,
      );
      final decoded = jsonDecode(utf8.decode(response.bytes));
      if (decoded is! List) return const [];
      final rows = decoded.whereType<Map<String, dynamic>>().toList();
      for (final r in rows) {
        final ts = (r['server_updated_at'] as num?)?.toInt() ?? 0;
        if (ts > maxCursor) maxCursor = ts;
      }
      return rows;
    }

    final results = await Future.wait([
      fetchTable('subjects'),
      fetchTable('tags'),
      fetchTable('media_assets'),
      fetchTable('notes'),
      fetchTable('note_tags'),
      fetchTable('note_blocks'),
      fetchTable('drawing_strokes'),
      fetchTable('note_media_refs'),
    ]);

    return SyncChangeBundle(
      subjects: results[0],
      tags: results[1],
      mediaAssets: results[2],
      notes: results[3],
      noteTags: results[4],
      noteBlocks: results[5],
      drawingStrokes: results[6],
      noteMediaRefs: results[7],
      serverCursorMs: maxCursor,
    );
  }

  @override
  Future<bool> mediaExists({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
  }) async {
    final uri = Uri.parse(
      '${_base(config.supabaseUrl)}/storage/v1/object/$storageBucket/$remoteKey',
    );
    try {
      final res = await _rawRequest(
        method: 'HEAD',
        uri: uri,
        headers: _authHeaders(config.supabaseAnonKey, session.accessToken),
        allowNotFound: true,
      );
      return res.statusCode >= 200 && res.statusCode < 300;
    } on SyncNetworkException catch (e) {
      if (e.isOffline) rethrow;
      return false;
    }
  }

  @override
  Future<void> uploadMedia({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final uri = Uri.parse(
      '${_base(config.supabaseUrl)}/storage/v1/object/$storageBucket/$remoteKey',
    );
    final headers = _authHeaders(config.supabaseAnonKey, session.accessToken)
      ..['Content-Type'] = mimeType
      ..['x-upsert'] = 'true';
    await _rawRequest(
      method: 'POST',
      uri: uri,
      headers: headers,
      bodyBytes: bytes,
    );
  }

  @override
  Future<Uint8List> downloadMedia({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
  }) async {
    final uri = Uri.parse(
      '${_base(config.supabaseUrl)}/storage/v1/object/$storageBucket/$remoteKey',
    );
    final res = await _rawRequest(
      method: 'GET',
      uri: uri,
      headers: _authHeaders(config.supabaseAnonKey, session.accessToken),
    );
    return res.bytes;
  }

  Map<String, String> _authHeaders(String anonKey, String accessToken) => {
        'apikey': anonKey,
        'Authorization': 'Bearer $accessToken',
      };

  SyncSession _parseAuthSession(
    Map<String, dynamic> data, {
    required String fallbackEmail,
  }) {
    final accessToken = data['access_token'] as String?;
    final refreshToken = data['refresh_token'] as String?;
    final user = data['user'] as Map<String, dynamic>?;
    final userId = user?['id'] as String?;
    if (accessToken == null || refreshToken == null || userId == null) {
      throw const SyncNetworkException(
        'Conta criada ou pendente de confirmação por e-mail antes do login.',
      );
    }
    final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 3600;
    final expiresAtMs =
        DateTime.now().toUtc().millisecondsSinceEpoch + expiresIn * 1000;
    return SyncSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      userId: userId,
      email: (user?['email'] as String?) ?? fallbackEmail,
      expiresAtMs: expiresAtMs,
    );
  }

  Future<Map<String, dynamic>> _jsonRequest({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
  }) async {
    final res = await _rawRequest(
      method: method,
      uri: uri,
      headers: headers,
      bodyBytes: utf8.encode(jsonEncode(body)),
    );
    final decoded = jsonDecode(utf8.decode(res.bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const SyncNetworkException('Resposta inesperada do servidor.');
    }
    return decoded;
  }

  Future<_HttpResponse> _rawRequest({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    List<int>? bodyBytes,
    bool allowNotFound = false,
  }) async {
    try {
      final request = await _client.openUrl(method, uri).timeout(timeout);
      headers.forEach(request.headers.set);
      if (bodyBytes != null) {
        request.add(bodyBytes);
      }
      final response = await request.close().timeout(timeout);
      final chunks = BytesBuilder();
      await for (final chunk in response.timeout(timeout)) {
        chunks.add(chunk);
      }
      final bytes = chunks.toBytes();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return _HttpResponse(response.statusCode, bytes);
      }
      if (allowNotFound &&
          (response.statusCode == 404 || response.statusCode == 400)) {
        return _HttpResponse(response.statusCode, bytes);
      }
      final message = _extractErrorMessage(bytes, response.statusCode);
      throw SyncNetworkException(message);
    } on SocketException {
      throw const SyncNetworkException(
        'Sem conexão com a internet. Suas alterações continuam salvas localmente.',
        isOffline: true,
      );
    } on TimeoutException {
      throw const SyncNetworkException(
        'Tempo esgotado ao contactar a nuvem. Tentaremos novamente.',
        isOffline: true,
      );
    } on HandshakeException {
      throw const SyncNetworkException(
        'Falha TLS ao conectar ao servidor Supabase.',
        isOffline: true,
      );
    } on HttpException catch (e) {
      throw SyncNetworkException('Erro HTTP: ${e.message}', isOffline: true);
    }
  }

  String _extractErrorMessage(Uint8List bytes, int statusCode) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map) {
        final msg = decoded['error_description'] ??
            decoded['msg'] ??
            decoded['message'] ??
            decoded['error'];
        if (msg is String && msg.trim().isNotEmpty) {
          return 'Servidor ($statusCode): $msg';
        }
      }
    } catch (_) {}
    return 'Falha na sincronização (HTTP $statusCode).';
  }
}

class _HttpResponse {
  const _HttpResponse(this.statusCode, this.bytes);

  final int statusCode;
  final Uint8List bytes;
}
