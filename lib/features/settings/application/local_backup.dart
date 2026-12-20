import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show TableInfo;
import 'package:flutter/foundation.dart' show immutable;
import 'package:path/path.dart' as p;

import '../../../data/local/database.dart';
import '../../editor/application/note_images.dart';

/// Resumo verificado do conteúdo de um arquivo `.studybackup` antes de restaurar.
@immutable
class BackupSummary {
  const BackupSummary({
    required this.subjectsCount,
    required this.notesCount,
    required this.tagsCount,
    required this.mediaAssetsCount,
    required this.drawingStrokesCount,
    required this.fileBytes,
  });

  final int subjectsCount;
  final int notesCount;
  final int tagsCount;
  final int mediaAssetsCount;
  final int drawingStrokesCount;
  final int fileBytes;

  String get formattedSize {
    if (fileBytes < 1024) return '$fileBytes B';
    if (fileBytes < 1024 * 1024) {
      return '${(fileBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(fileBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// Backup e restauração completos em arquivo único `.studybackup` (SQLite +
/// mídias locais + checksum SHA-256), com compatibilidade retroativa para
/// colunas opcionais adicionadas em migrações futuras.
class LocalBackup {
  LocalBackup(this.db, this.images);

  final AppDatabase db;
  final NoteImages images;

  static final _magic = ascii.encode('StudyNotes Backup v1\n');
  static const _digestLength = 32;
  static const _maxRecord = 64 * 1024 * 1024;

  static const Set<String> _optionalTables = {'folders'};

  List<TableInfo> get _tables => [
        db.subjectsTable,
        db.foldersTable,
        db.tagsTable,
        db.mediaAssetsTable,
        db.notesTable,
        db.noteTagsTable,
        db.noteBlocksTable,
        db.drawingStrokesTable,
        db.noteMediaRefsTable,
        db.appSettingsTable,
        db.syncStateTable,
        db.syncOutboxTable,
      ];

  static Future<void> _writeRecord(RandomAccessFile out, Object value) async {
    final bytes = utf8.encode(jsonEncode(value));
    if (bytes.length > _maxRecord) {
      throw const FormatException('Um registro ultrapassa 64 MB.');
    }
    final size = ByteData(4)..setUint32(0, bytes.length);
    await out.writeFrom(size.buffer.asUint8List());
    await out.writeFrom(bytes);
  }

  static Future<Uint8List> _read(RandomAccessFile input, int size) async {
    final bytes = await input.read(size);
    if (bytes.length != size) {
      throw const FormatException('Backup incompleto.');
    }
    return bytes;
  }

  static Future<List<dynamic>> _readRecord(RandomAccessFile input) async {
    final length = ByteData.sublistView(await _read(input, 4)).getUint32(0);
    if (length > _maxRecord) {
      throw const FormatException('Registro inválido.');
    }
    final record = jsonDecode(utf8.decode(await _read(input, length)));
    if (record is! List) {
      throw const FormatException('Registro inválido.');
    }
    return record;
  }

  /// Valida cabeçalho, integridade SHA-256, compatibilidade de esquema e extrai
  /// um [BackupSummary] sem alterar nenhum dado local.
  Future<BackupSummary> inspect(File source) async {
    final size = await source.length();
    if (size < _magic.length + _digestLength) {
      throw const FormatException('Backup incompleto.');
    }
    final end = size - _digestLength;
    final digest = await sha256.bind(source.openRead(0, end)).single;
    final input = await source.open();
    try {
      await _verifyHeaderAndDigest(input, end, digest);
      final counts = <String, int>{};
      for (final table in _tables) {
        final (columns, missingNullable, rowCount) =
            await _readTableHeader(input, table);
        if (rowCount == -1) {
          counts[table.actualTableName] = 0;
          continue;
        }
        counts[table.actualTableName] = rowCount;
        for (var i = 0; i < rowCount; i++) {
          final values = await _readRecord(input);
          if (values.length != columns.length) {
            throw const FormatException('Registro incompleto.');
          }
          final row = Map<String, dynamic>.fromIterables(columns, values);
          if (table.actualTableName == 'drawing_strokes') {
            final rawBlob = row['points_blob'];
            final pointCount = row['point_count'];
            if (rawBlob is! String || pointCount is! int) {
              throw const FormatException('Traço inválido.');
            }
            final points = base64Decode(rawBlob);
            if (points.isEmpty || points.length != pointCount * 20) {
              throw const FormatException('Traço inválido.');
            }
            row['points_blob'] = points;
          } else if (table.actualTableName == 'media_assets') {
            final id = row['id'];
            final byteSize = row['byte_size'];
            if (id is! String || byteSize is! int) {
              throw const FormatException('Imagem inválida.');
            }
            await images.file(id);
            if (byteSize < 0 ||
                byteSize > NoteImages.maxBytes ||
                row['sha256'] != id ||
                row['local_rel_path'] != 'media/$id') {
              throw const FormatException('Imagem inválida.');
            }
            final bytes = await _read(input, byteSize);
            if (sha256.convert(bytes).toString() != id) {
              throw const FormatException('Imagem corrompida.');
            }
          }
          await table.map({
            ...row,
            for (final col in missingNullable) col: null,
          });
        }
      }
      if (await input.position() != end) {
        throw const FormatException('Conteúdo inesperado no backup.');
      }
      return BackupSummary(
        subjectsCount: counts['subjects'] ?? 0,
        notesCount: counts['notes'] ?? 0,
        tagsCount: counts['tags'] ?? 0,
        mediaAssetsCount: counts['media_assets'] ?? 0,
        drawingStrokesCount: counts['drawing_strokes'] ?? 0,
        fileBytes: size,
      );
    } finally {
      await input.close();
    }
  }

  /// Cria um backup completo e íntegro no destino (preferencialmente temporário).
  Future<void> create(File target) async {
    final out = await target.open(mode: FileMode.write);
    try {
      await out.writeFrom(_magic);
      await db.transaction(() async {
        for (final table in _tables) {
          final name = table.actualTableName;
          final columns = table.$columns.map((c) => c.$name).toList();
          final count = (await db
                  .customSelect('SELECT COUNT(*) AS n FROM $name')
                  .getSingle())
              .read<int>('n');
          await _writeRecord(out, [name, count, columns]);
          for (var offset = 0; offset < count; offset += 100) {
            final rows = await db
                .customSelect(
                  'SELECT * FROM $name ORDER BY rowid LIMIT 100 OFFSET $offset',
                )
                .get();
            for (final row in rows) {
              await _writeRecord(out, [
                for (final col in columns)
                  if (row.data[col] case final Uint8List bytes)
                    base64Encode(bytes)
                  else
                    row.data[col],
              ]);
              if (name == 'media_assets') {
                final id = row.read<String>('id');
                final file = await images.file(id);
                final bytes = await file.readAsBytes();
                if (bytes.length != row.read<int>('byte_size') ||
                    bytes.length > NoteImages.maxBytes ||
                    sha256.convert(bytes).toString() != id) {
                  throw const FormatException(
                    'Uma imagem local está danificada.',
                  );
                }
                await out.writeFrom(bytes);
              }
            }
          }
        }
      });
    } finally {
      await out.close();
    }
    final checksum = await sha256.bind(target.openRead()).single;
    await target.writeAsBytes(
      checksum.bytes,
      mode: FileMode.append,
      flush: true,
    );
  }

  /// Valida e restaura atomicamente o banco SQLite, o índice FTS5 e todas as
  /// mídias locais a partir de um `.studybackup`. Falhas preservam os dados atuais.
  Future<void> restore(File source) async {
    final size = await source.length();
    if (size < _magic.length + _digestLength) {
      throw const FormatException('Backup incompleto.');
    }
    final end = size - _digestLength;
    final digest = await sha256.bind(source.openRead(0, end)).single;
    final input = await source.open();
    Directory? staging;
    try {
      await _verifyHeaderAndDigest(input, end, digest);
      final root = await images.directory();
      await root.create(recursive: true);
      final stage = await root.createTemp('restauracao-');
      staging = stage;
      await db.transaction(() async {
        for (final table in _tables.reversed) {
          await db.customStatement('DELETE FROM ${table.actualTableName}');
        }
        for (final table in _tables) {
          await _restoreTable(input, table, stage);
        }
        if (await input.position() != end) {
          throw const FormatException('Conteúdo inesperado no backup.');
        }
        await db.customStatement('DELETE FROM notes_fts');
        final notes = await db
            .customSelect('SELECT id FROM notes WHERE deleted_at IS NULL')
            .get();
        for (final row in notes) {
          await db.reindexNoteFts(row.read<String>('id'));
        }
        // IDs são hashes do conteúdo. Até o commit, os arquivos antigos continuam válidos.
        await for (final entry in stage.list()) {
          final dest = await images.file(p.basename(entry.path));
          await dest.parent.create(recursive: true);
          await entry.rename(dest.path);
        }
        db.markTablesUpdated(_tables);
      });
    } finally {
      await input.close();
      if (staging != null && await staging.exists()) {
        await staging.delete(recursive: true);
      }
    }
  }

  Future<void> _verifyHeaderAndDigest(
    RandomAccessFile input,
    int end,
    Digest computed,
  ) async {
    if (ascii.decode(await _read(input, _magic.length)) !=
        ascii.decode(_magic)) {
      throw const FormatException('Formato ou versão de backup incompatível.');
    }
    await input.setPosition(end);
    if (Digest(await _read(input, _digestLength)) != computed) {
      throw const FormatException('O arquivo está incompleto ou danificado.');
    }
    await input.setPosition(_magic.length);
  }

  /// Lê o cabeçalho da tabela aceitando backups de versões anteriores que não
  /// possuam colunas opcionais (`nullable`) adicionadas posteriormente.
  Future<(List<String>, List<String>, int)> _readTableHeader(
    RandomAccessFile input,
    TableInfo table,
  ) async {
    final name = table.actualTableName;
    final isOptional = _optionalTables.contains(name);
    final startPos = isOptional ? await input.position() : 0;
    final header = await _readRecord(input);
    if (isOptional &&
        header.length == 3 &&
        header[0] != name) {
      await input.setPosition(startPos);
      return (const <String>[], const <String>[], -1);
    }
    if (header.length != 3 ||
        header[0] != name ||
        header[1] is! int ||
        (header[1] as int) < 0 ||
        header[2] is! List) {
      throw const FormatException('Tabela incompatível.');
    }
    final columns = List<String>.from(header[2] as List);
    final uniqueCols = columns.toSet();
    final columnsByName = {for (final c in table.$columns) c.$name: c};
    if (uniqueCols.length != columns.length ||
        !columnsByName.keys.toSet().containsAll(uniqueCols)) {
      throw const FormatException('Colunas incompatíveis.');
    }
    final missingNullable = <String>[];
    for (final col in table.$columns) {
      if (!uniqueCols.contains(col.$name)) {
        if (!col.$nullable) {
          throw const FormatException('Colunas incompatíveis.');
        }
        missingNullable.add(col.$name);
      }
    }
    return (columns, missingNullable, header[1] as int);
  }

  Future<void> _restoreTable(
    RandomAccessFile input,
    TableInfo table,
    Directory stage,
  ) async {
    final (columns, missingNullable, rowCount) =
        await _readTableHeader(input, table);
    if (rowCount == -1) return;
    final name = table.actualTableName;
    final marks = List.filled(columns.length, '?').join(',');
    final insert = 'INSERT INTO $name (${columns.join(',')}) VALUES ($marks)';

    for (var i = 0; i < rowCount; i++) {
      final values = await _readRecord(input);
      if (values.length != columns.length) {
        throw const FormatException('Registro incompleto.');
      }
      final row = Map<String, dynamic>.fromIterables(columns, values);
      if (name == 'drawing_strokes') {
        final rawBlob = row['points_blob'];
        final pointCount = row['point_count'];
        if (rawBlob is! String || pointCount is! int) {
          throw const FormatException('Traço inválido.');
        }
        final points = base64Decode(rawBlob);
        if (points.isEmpty || points.length != pointCount * 20) {
          throw const FormatException('Traço inválido.');
        }
        row['points_blob'] = points;
      } else if (name == 'media_assets') {
        final id = row['id'];
        final size = row['byte_size'];
        if (id is! String || size is! int) {
          throw const FormatException('Imagem inválida.');
        }
        final dest = await images.file(id);
        if (size < 0 ||
            size > NoteImages.maxBytes ||
            row['sha256'] != id ||
            row['local_rel_path'] != 'media/$id') {
          throw const FormatException('Imagem inválida.');
        }
        final bytes = await _read(input, size);
        if (sha256.convert(bytes).toString() != id) {
          throw const FormatException('Imagem corrompida.');
        }
        if (!await dest.exists() ||
            (await sha256.bind(dest.openRead()).single).toString() != id) {
          await File(p.join(stage.path, id)).writeAsBytes(bytes, flush: true);
        }
      }
      await table.map({
        ...row,
        for (final col in missingNullable) col: null,
      });
      await db.customStatement(insert, row.values.toList());
    }
  }
}
