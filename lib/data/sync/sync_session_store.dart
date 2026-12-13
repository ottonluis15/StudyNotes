import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'sync_models.dart';

/// Contrato para armazenamento isolado de tokens de sessão fora do `.studybackup`.
abstract class SyncSessionStore {
  Future<SyncSession?> read();
  Future<void> write(SyncSession session);
  Future<void> clear();
}

/// Armazena a sessão de sincronização em arquivo dedicado no diretório de suporte
/// do aplicativo (nunca incluído no `.studybackup`). Pode ser substituído por
/// `flutter_secure_storage` sem alterar o motor de sincronização.
class FileSyncSessionStore implements SyncSessionStore {
  FileSyncSessionStore({
    Future<Directory> Function()? directory,
  }) : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;

  Future<File> _file() async =>
      File(p.join((await _directory()).path, 'sync_session.json'));

  @override
  Future<SyncSession?> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return SyncSession.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(SyncSession session) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final staged = File('${file.path}.tmp');
    await staged.writeAsString(jsonEncode(session.toJson()), flush: true);
    await staged.rename(file.path);
  }

  @override
  Future<void> clear() async {
    final file = await _file();
    if (await file.exists()) {
      await file.delete();
    }
  }
}

/// Implementação em memória para testes automatizados isolados.
class InMemorySyncSessionStore implements SyncSessionStore {
  SyncSession? _session;

  @override
  Future<SyncSession?> read() async => _session;

  @override
  Future<void> write(SyncSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}
