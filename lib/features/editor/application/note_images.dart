import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../data/local/database.dart';
import '../domain/media_asset_entity.dart';

/// Gerencia importação, deduplicação por SHA-256, metadados no SQLite e limpeza
/// segura de mídias armazenadas localmente em `<appSupport>/media/`.
class NoteImages {
  NoteImages(this.db, {this.directory = getApplicationSupportDirectory});

  final AppDatabase db;
  final Future<Directory> Function() directory;
  static const maxBytes = 32 * 1024 * 1024;
  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  static String? _mime(Uint8List b) {
    if (b.length < 12) return null;
    if (b[0] == 137 && b[1] == 80 && b[2] == 78 && b[3] == 71) {
      return 'image/png';
    }
    if (b[0] == 255 && b[1] == 216) return 'image/jpeg';
    if (String.fromCharCodes(b.take(3)) == 'GIF') return 'image/gif';
    if (String.fromCharCodes(b.take(4)) == 'RIFF' &&
        String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') {
      return 'image/webp';
    }
    if (b[0] == 66 && b[1] == 77) return 'image/bmp';
    if (String.fromCharCodes(b.sublist(4, 8)) == 'ftyp') {
      final brand = String.fromCharCodes(b.sublist(8, 12));
      if (const {'heic', 'heix', 'mif1'}.contains(brand)) return 'image/heic';
      if (brand == 'avif') return 'image/avif';
    }
    return null;
  }

  Future<File> file(String id) async {
    if (!_sha256Pattern.hasMatch(id)) {
      throw const FormatException('Imagem inválida.');
    }
    return File(p.join((await directory()).path, 'media', id));
  }

  /// Importa bytes validados, salva atomicamente em disco e registra em `media_assets`.
  /// Arquivos idênticos reutilizam o mesmo registro e arquivo local (deduplicação).
  Future<String> import(Uint8List bytes, String name) async {
    if (bytes.length > maxBytes) {
      throw const FormatException('Escolha uma imagem de até 32 MB.');
    }
    final mime = _mime(bytes);
    if (mime == null) {
      throw const FormatException('Formato de imagem não reconhecido.');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    late final int width;
    late final int height;
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        width = descriptor.width;
        height = descriptor.height;
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }

    final id = sha256.convert(bytes).toString();
    final dest = await file(id);
    if (!await dest.exists()) {
      await dest.parent.create(recursive: true);
      final staged = File('${dest.path}.${const Uuid().v4()}.tmp');
      try {
        await staged.writeAsBytes(bytes, flush: true);
        try {
          await staged.rename(dest.path);
        } on FileSystemException {
          if (!await dest.exists()) rethrow;
        }
      } finally {
        if (await staged.exists()) await staged.delete();
      }
    }

    final safeName = p.basename(name).trim();
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await db.transaction(() async {
      final existing = await (db.select(db.mediaAssetsTable)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      await db.into(db.mediaAssetsTable).insert(
            MediaAssetsTableCompanion.insert(
              id: id,
              sha256: id,
              mimeType: mime,
              originalName: Value(safeName.isEmpty ? 'imagem' : safeName),
              localRelPath: 'media/$id',
              widthPx: Value(width),
              heightPx: Value(height),
              byteSize: bytes.length,
              createdAt: now,
            ),
            mode: InsertMode.insertOrIgnore,
          );
      if (existing == null) {
        await db.enqueueOutbox(
          entityType: 'media_asset',
          entityId: id,
          op: 'upsert',
          payload: {
            'id': id,
            'mime_type': mime,
            'byte_size': bytes.length,
            'width_px': width,
            'height_px': height,
          },
        );
      }
    });
    return id;
  }

  /// Obtém metadados locais de uma mídia pelo ID (SHA-256).
  Future<MediaAssetEntity?> getAsset(String id) async {
    if (!_sha256Pattern.hasMatch(id)) return null;
    final row = await (db.select(db.mediaAssetsTable)
          ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
        .getSingleOrNull();
    return row == null ? null : _mapRow(row);
  }

  /// Lista todas as mídias referenciadas por uma nota em `note_media_refs`.
  Future<List<MediaAssetEntity>> listAssetsForNote(String noteId) async {
    final rows = await db.customSelect(
      'SELECT m.* FROM media_assets m '
      'INNER JOIN note_media_refs r ON r.media_id = m.id '
      'WHERE r.note_id = ? AND m.deleted_at IS NULL '
      'ORDER BY m.created_at ASC',
      variables: [Variable.withString(noteId)],
    ).get();
    return rows
        .map(
          (r) => MediaAssetEntity(
            id: r.read<String>('id'),
            sha256: r.read<String>('sha256'),
            mimeType: r.read<String>('mime_type'),
            originalName: r.readNullable<String>('original_name'),
            localRelPath: r.read<String>('local_rel_path'),
            byteSize: r.read<int>('byte_size'),
            widthPx: r.readNullable<int>('width_px'),
            heightPx: r.readNullable<int>('height_px'),
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              r.read<int>('created_at'),
              isUtc: true,
            ),
          ),
        )
        .toList();
  }

  /// Remove arquivos físicos órfãos em `media/` que não possuem mais registro
  /// em `media_assets` (após limpeza de metadados órfãos), preservando `.tmp`.
  Future<int> purgeUnreferencedFiles() async {
    await db.purgeOrphanMediaMetadata();
    final mediaDir = Directory(p.join((await directory()).path, 'media'));
    if (!await mediaDir.exists()) return 0;

    final referencedRows = await db.select(db.mediaAssetsTable).get();
    final referencedIds = referencedRows.map((r) => r.id).toSet();

    var removed = 0;
    await for (final entity in mediaDir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!_sha256Pattern.hasMatch(name)) continue;
      if (!referencedIds.contains(name)) {
        try {
          await entity.delete();
          removed++;
        } on FileSystemException {
          // Ignora arquivo em uso momentâneo; será coletado na próxima limpeza.
        }
      }
    }
    return removed;
  }

  MediaAssetEntity _mapRow(MediaAssetRow row) => MediaAssetEntity(
        id: row.id,
        sha256: row.sha256,
        mimeType: row.mimeType,
        originalName: row.originalName,
        localRelPath: row.localRelPath,
        byteSize: row.byteSize,
        widthPx: row.widthPx,
        heightPx: row.heightPx,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          row.createdAt,
          isUtc: true,
        ),
      );
}
