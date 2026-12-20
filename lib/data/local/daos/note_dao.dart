import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/fractional_index.dart';
import '../../../features/editor/domain/ink_stroke.dart';
import '../../../features/notes/domain/folder_entity.dart';
import '../../../features/notes/domain/note_entity.dart';
import '../../../features/tags/domain/tag_entity.dart';
import '../database.dart';
import '../tables/app_tables.dart';

part 'note_dao.g.dart';

enum NoteSortOrder { updatedDesc, createdDesc, titleAsc }

/// Payload de bloco para persistência transacional no banco local.
class NoteBlockWriteModel {
  const NoteBlockWriteModel({
    required this.id,
    this.parentBlockId,
    this.mediaId,
    this.strokes = const [],
    required this.type,
    required this.orderKey,
    required this.contentJson,
    required this.plainText,
  });

  final String id;
  final String? parentBlockId;
  final String? mediaId;
  final List<dynamic> strokes;
  final String type;
  final String orderKey;
  final String contentJson;
  final String plainText;
}

@DriftAccessor(
  tables: [
    NotesTable,
    FoldersTable,
    SubjectsTable,
    NoteBlocksTable,
    TagsTable,
    NoteTagsTable,
    SyncOutboxTable,
  ],
)
class NoteDao extends DatabaseAccessor<AppDatabase> with _$NoteDaoMixin {
  NoteDao(super.db);

  static const Uuid _uuid = Uuid();

  static const String _noteSelect = '''
    SELECT n.id, n.subject_id, n.folder_id, f.name AS folder_name,
           n.title, n.preview_text, n.has_drawings,
           n.has_media, n.is_pinned, n.created_at, n.updated_at, n.deleted_at,
           s.name AS subject_name, s.color_hex AS subject_color_hex,
           CASE WHEN s.deleted_at IS NOT NULL THEN 1 ELSE 0 END AS subject_deleted
    FROM notes n
    INNER JOIN subjects s ON s.id = n.subject_id
    LEFT JOIN folders f ON f.id = n.folder_id AND f.deleted_at IS NULL
  ''';

  Stream<List<NoteEntity>> watchNotes({
    String? subjectId,
    String? tagId,
    bool onlyPinned = false,
    bool includeArchivedSubjects = false,
    NoteSortOrder sortOrder = NoteSortOrder.updatedDesc,
  }) {
    final where = <String>['n.deleted_at IS NULL', 's.deleted_at IS NULL'];
    final vars = <Variable<Object>>[];

    if (!includeArchivedSubjects) where.add('s.is_archived = 0');
    if (subjectId != null) {
      where.add('n.subject_id = ?');
      vars.add(Variable.withString(subjectId));
    }
    if (onlyPinned) where.add('n.is_pinned = 1');
    if (tagId != null) {
      where.add(
        'EXISTS (SELECT 1 FROM note_tags nt '
        'WHERE nt.note_id = n.id AND nt.tag_id = ? AND nt.deleted_at IS NULL)',
      );
      vars.add(Variable.withString(tagId));
    }

    final orderSql = switch (sortOrder) {
      NoteSortOrder.updatedDesc => 'n.is_pinned DESC, n.updated_at DESC',
      NoteSortOrder.createdDesc => 'n.is_pinned DESC, n.created_at DESC',
      NoteSortOrder.titleAsc => 'n.is_pinned DESC, n.title COLLATE NOCASE ASC',
    };

    return customSelect(
      '$_noteSelect WHERE ${where.join(' AND ')} ORDER BY $orderSql',
      variables: vars,
      readsFrom: {
        notesTable,
        foldersTable,
        subjectsTable,
        noteTagsTable,
        tagsTable,
      },
    ).watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<String>('id')).toList();
      final tagsByNote = await _loadTagsForNoteIds(ids);
      return rows
          .map((r) => _mapRow(r, tagsByNote[r.read<String>('id')] ?? const []))
          .toList();
    });
  }

  Stream<NoteEntity?> watchNoteById(String noteId) {
    return customSelect(
      '$_noteSelect WHERE n.id = ? AND n.deleted_at IS NULL',
      variables: [Variable.withString(noteId)],
      readsFrom: {
        notesTable,
        foldersTable,
        subjectsTable,
        noteTagsTable,
        tagsTable,
      },
    ).watchSingleOrNull().asyncMap((row) async {
      if (row == null) return null;
      final tags = await _loadTagsForNoteIds([noteId]);
      return _mapRow(row, tags[noteId] ?? const []);
    });
  }

  /// Observa notas enviadas à lixeira, ordenadas pela exclusão mais recente.
  Stream<List<NoteEntity>> watchTrashedNotes() {
    return customSelect(
      '$_noteSelect WHERE n.deleted_at IS NOT NULL ORDER BY n.deleted_at DESC',
      readsFrom: {
        notesTable,
        foldersTable,
        subjectsTable,
        noteTagsTable,
        tagsTable,
      },
    ).watch().asyncMap((rows) async {
      final ids = rows.map((r) => r.read<String>('id')).toList();
      final tagsByNote = await _loadTagsForNoteIds(ids);
      return rows
          .map((r) => _mapRow(r, tagsByNote[r.read<String>('id')] ?? const []))
          .toList();
    });
  }

  /// Conta matérias na lixeira mais notas excluídas fora do lote de uma matéria na lixeira.
  Stream<int> watchTrashCount() {
    return customSelect(
      '''
      SELECT
        (SELECT COUNT(*) FROM subjects WHERE deleted_at IS NOT NULL) +
        (SELECT COUNT(*)
         FROM notes n
         INNER JOIN subjects s ON s.id = n.subject_id
         WHERE n.deleted_at IS NOT NULL
           AND (s.deleted_at IS NULL
                OR n.delete_batch_id IS NULL
                OR s.delete_batch_id IS NULL
                OR n.delete_batch_id != s.delete_batch_id)) AS total
      ''',
      readsFrom: {subjectsTable, notesTable},
    ).watchSingle().map((row) => row.read<int>('total'));
  }

  Future<List<NoteBlockRow>> _storedBlocks(String noteId) {
    return (select(noteBlocksTable)
          ..where((t) => t.noteId.equals(noteId) & t.deletedAt.isNull())
          ..orderBy([(t) => OrderingTerm.asc(t.orderKey)]))
        .get();
  }

  static bool _isInkBlockType(String type) =>
      type == 'drawing' || type == 'page_ink' || type == 'canvas_drawing';

  Future<List<NoteBlockRow>> getBlocksForNote(String noteId) =>
      transaction(() async {
        final blocks = await _storedBlocks(noteId);
        if (!blocks.any((b) => _isInkBlockType(b.type))) return blocks;
        final table = db.drawingStrokesTable;
        final query = select(table).join([
          innerJoin(
            noteBlocksTable,
            noteBlocksTable.id.equalsExp(table.blockId),
            useColumns: false,
          ),
        ])
          ..where(
            noteBlocksTable.noteId.equals(noteId) &
                noteBlocksTable.deletedAt.isNull() &
                table.deletedAt.isNull(),
          )
          ..orderBy([OrderingTerm.asc(table.zIndex)]);
        final byBlock = <String, List<Map<String, dynamic>>>{};
        for (final joined in await query.get()) {
          final s = joined.readTable(table);
          byBlock.putIfAbsent(s.blockId, () => []).add({
            'id': s.id.substring(s.blockId.length + 1),
            'tool': s.toolType,
            'color': s.colorArgb,
            'width': s.baseWidth,
            'opacity': s.opacity,
            'points': base64Encode(s.pointsBlob),
          });
        }
        return [
          for (final b in blocks)
            if (_isInkBlockType(b.type))
              b.copyWith(
                contentJson: jsonEncode({
                  ...jsonDecode(b.contentJson) as Map,
                  'ink': byBlock[b.id] ?? [],
                }),
              )
            else
              b,
        ];
      });

  Future<void> _saveInk(NoteBlockWriteModel block, int now) async {
    final t = db.drawingStrokesTable;
    final query = selectOnly(t)
      ..addColumns([t.id, t.zIndex])
      ..where(t.blockId.equals(block.id));
    final remaining = {
      for (final row in await query.get()) row.read(t.id)!: row.read(t.zIndex)!,
    };
    for (var index = 0; index < block.strokes.length; index++) {
      final value = block.strokes[index] as Map;
      // A geometria é imutável por ID. Mover um traço produz um novo ID.
      final id = '${block.id}:${value['id']}';
      final oldIndex = remaining.remove(id);
      if (oldIndex == null) {
        final s = InkStroke.read(value);
        final box = s.bounds;
        await into(t).insert(
          DrawingStrokesTableCompanion.insert(
            id: id,
            blockId: block.id,
            zIndex: index,
            toolType: s.tool,
            colorArgb: s.argb,
            baseWidth: s.width,
            opacity: s.opacity,
            minX: box.left,
            minY: box.top,
            maxX: box.right,
            maxY: box.bottom,
            pointCount: s.points.length,
            pointsBlob: s.bytes,
            createdAt: now,
            updatedAt: now,
          ),
        );
      } else if (oldIndex != index) {
        await (update(t)..where((s) => s.id.equals(id))).write(
          DrawingStrokesTableCompanion(
            zIndex: Value(index),
            updatedAt: Value(now),
          ),
        );
      }
    }
    for (final id in remaining.keys) {
      await (delete(t)..where((s) => s.id.equals(id))).go();
    }
  }

  /// Observa as subpastas ativas de uma matéria com contagem de notas ativas.
  Stream<List<FolderEntity>> watchFolders(String subjectId) {
    return customSelect(
      '''
      SELECT f.id, f.subject_id, f.name, f.color_hex, f.icon_key, f.sort_order,
             f.created_at, f.updated_at,
             (SELECT COUNT(*) FROM notes n
              WHERE n.folder_id = f.id AND n.deleted_at IS NULL) AS note_count
      FROM folders f
      WHERE f.subject_id = ? AND f.deleted_at IS NULL
      ORDER BY f.sort_order ASC, f.name COLLATE NOCASE ASC
      ''',
      variables: [Variable.withString(subjectId)],
      readsFrom: {foldersTable, notesTable},
    ).watch().map((rows) {
      return rows
          .map(
            (r) => FolderEntity(
              id: r.read<String>('id'),
              subjectId: r.read<String>('subject_id'),
              name: r.read<String>('name'),
              colorHex: r.readNullable<String>('color_hex'),
              iconKey: r.read<String>('icon_key'),
              sortOrder: r.read<String>('sort_order'),
              noteCount: r.read<int>('note_count'),
              createdAt: DateTime.fromMillisecondsSinceEpoch(
                r.read<int>('created_at'),
                isUtc: true,
              ),
              updatedAt: DateTime.fromMillisecondsSinceEpoch(
                r.read<int>('updated_at'),
                isUtc: true,
              ),
            ),
          )
          .toList();
    });
  }

  Future<String> createFolder({
    required String subjectId,
    required String name,
    String? colorHex,
    String iconKey = 'folder',
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('O nome da pasta não pode ficar vazio.');
    }
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final id = _uuid.v7();

    await transaction(() async {
      final last = await (select(foldersTable)
            ..where((t) => t.subjectId.equals(subjectId) & t.deletedAt.isNull())
            ..orderBy([(t) => OrderingTerm.desc(t.sortOrder)])
            ..limit(1))
          .getSingleOrNull();
      final sortOrder = last == null
          ? FractionalIndex.initial
          : FractionalIndex.between(last.sortOrder, null);

      await into(foldersTable).insert(
        FoldersTableCompanion.insert(
          id: id,
          subjectId: subjectId,
          name: cleanName,
          colorHex: Value(colorHex),
          iconKey: Value(iconKey),
          sortOrder: sortOrder,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.enqueueOutbox(
        entityType: 'folder',
        entityId: id,
        op: 'upsert',
        payload: {
          'id': id,
          'subject_id': subjectId,
          'name': cleanName,
          'color_hex': colorHex,
        },
      );
    });
    return id;
  }

  Future<void> updateFolder({
    required String folderId,
    required String name,
    String? colorHex,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('O nome da pasta não pode ficar vazio.');
    }
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      await (update(foldersTable)..where((t) => t.id.equals(folderId))).write(
        FoldersTableCompanion(
          name: Value(cleanName),
          colorHex: Value(colorHex),
          updatedAt: Value(now),
        ),
      );
      await db.enqueueOutbox(
        entityType: 'folder',
        entityId: folderId,
        op: 'upsert',
        payload: {
          'id': folderId,
          'name': cleanName,
          'color_hex': colorHex,
          'updated_at': now,
        },
      );
    });
  }

  /// Move uma nota para uma pasta da mesma matéria (ou `null` para raiz).
  Future<void> moveNoteToFolder({
    required String noteId,
    required String? folderId,
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      final note = await (select(notesTable)
            ..where((t) => t.id.equals(noteId) & t.deletedAt.isNull()))
          .getSingleOrNull();
      if (note == null) return;
      if (folderId != null) {
        final folder = await (select(foldersTable)
              ..where(
                (t) =>
                    t.id.equals(folderId) &
                    t.subjectId.equals(note.subjectId) &
                    t.deletedAt.isNull(),
              ))
            .getSingleOrNull();
        if (folder == null) {
          throw StateError('A pasta de destino não pertence a esta matéria.');
        }
      }
      await (update(notesTable)..where((t) => t.id.equals(noteId))).write(
        NotesTableCompanion(
          folderId: Value(folderId),
          updatedAt: Value(now),
        ),
      );
      await db.enqueueOutbox(
        entityType: 'note',
        entityId: noteId,
        op: 'upsert',
        payload: {
          'id': noteId,
          'folder_id': folderId,
          'updated_at': now,
        },
      );
    });
  }

  /// Remove uma pasta. Se [deleteNotes] for `true`, envia as notas ativas da
  /// pasta para a lixeira; caso contrário, move-as para a raiz da matéria.
  Future<void> deleteFolder(
    String folderId, {
    required bool deleteNotes,
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final batchId = _uuid.v7();
    await transaction(() async {
      final notes = await (select(notesTable)
            ..where((t) => t.folderId.equals(folderId) & t.deletedAt.isNull()))
          .get();
      if (deleteNotes) {
        for (final n in notes) {
          await db.removeNoteFromFts(n.id);
        }
        await (update(notesTable)
              ..where(
                (t) => t.folderId.equals(folderId) & t.deletedAt.isNull(),
              ))
            .write(
          NotesTableCompanion(
            folderId: const Value(null),
            deletedAt: Value(now),
            deleteBatchId: Value(batchId),
            updatedAt: Value(now),
          ),
        );
      } else {
        await (update(notesTable)
              ..where(
                (t) => t.folderId.equals(folderId) & t.deletedAt.isNull(),
              ))
            .write(
          NotesTableCompanion(
            folderId: const Value(null),
            updatedAt: Value(now),
          ),
        );
      }
      await (update(foldersTable)..where((t) => t.id.equals(folderId))).write(
        FoldersTableCompanion(
          deletedAt: Value(now),
          deleteBatchId: Value(batchId),
          updatedAt: Value(now),
        ),
      );
      await db.enqueueOutbox(
        entityType: 'folder',
        entityId: folderId,
        op: 'delete',
        payload: {'id': folderId, 'delete_notes': deleteNotes},
      );
    });
  }

  Future<String> createNote({
    required String subjectId,
    String? folderId,
    String title = 'Sem título',
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final noteId = _uuid.v7();
    final cleanTitle = title.trim().isEmpty ? 'Sem título' : title.trim();

    await transaction(() async {
      final subject = await (select(subjectsTable)
            ..where((t) => t.id.equals(subjectId) & t.deletedAt.isNull()))
          .getSingleOrNull();
      if (subject == null) {
        throw StateError('A matéria selecionada não existe ou está na lixeira.');
      }

      String? validFolderId;
      if (folderId != null) {
        final folder = await (select(foldersTable)
              ..where(
                (t) =>
                    t.id.equals(folderId) &
                    t.subjectId.equals(subjectId) &
                    t.deletedAt.isNull(),
              ))
            .getSingleOrNull();
        validFolderId = folder?.id;
      }

      await into(notesTable).insert(
        NotesTableCompanion.insert(
          id: noteId,
          subjectId: subjectId,
          folderId: Value(validFolderId),
          title: Value(cleanTitle),
          createdAt: now,
          updatedAt: now,
        ),
      );
      await into(noteBlocksTable).insert(
        NoteBlocksTableCompanion.insert(
          id: _uuid.v7(),
          noteId: noteId,
          type: 'paragraph',
          orderKey: FractionalIndex.initial,
          contentJson: jsonEncode({'delta': <Object>[]}),
          updatedAt: now,
        ),
      );
      await db.reindexNoteFts(noteId);
      await db.enqueueOutbox(
        entityType: 'note',
        entityId: noteId,
        op: 'upsert',
        payload: {'id': noteId, 'subject_id': subjectId, 'title': cleanTitle},
      );
    });
    return noteId;
  }

  Future<void> updateNoteTitle(String noteId, String title) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final cleanTitle = title.trim().isEmpty ? 'Sem título' : title.trim();

    await transaction(() async {
      await (update(notesTable)..where((t) => t.id.equals(noteId))).write(
        NotesTableCompanion(title: Value(cleanTitle), updatedAt: Value(now)),
      );
      await db.reindexNoteFts(noteId);
      await db.enqueueOutbox(
        entityType: 'note',
        entityId: noteId,
        op: 'upsert',
        payload: {'id': noteId, 'title': cleanTitle, 'updated_at': now},
      );
    });
  }

  /// Persiste atomicamente blocos editados, atualiza prévia e reindexa FTS5.
  Future<void> saveNoteBlocks({
    required String noteId,
    required List<NoteBlockWriteModel> blocks,
    required String previewText,
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      final existing = await (select(noteBlocksTable)
            ..where((t) => t.noteId.equals(noteId) & t.deletedAt.isNull()))
          .get();
      final byId = {for (final r in existing) r.id: r};
      final incomingIds = blocks.map((b) => b.id).toSet();

      for (final row in existing) {
        if (!incomingIds.contains(row.id)) {
          await (update(noteBlocksTable)..where((t) => t.id.equals(row.id)))
              .write(
            NoteBlocksTableCompanion(
              deletedAt: Value(now),
              updatedAt: Value(now),
              version: Value(row.version + 1),
            ),
          );
        }
      }

      for (final b in blocks) {
        final prev = byId[b.id];
        if (prev == null) {
          await into(noteBlocksTable).insert(
            NoteBlocksTableCompanion.insert(
              id: b.id,
              noteId: noteId,
              parentBlockId: Value(b.parentBlockId),
              mediaId: Value(b.mediaId),
              type: b.type,
              orderKey: b.orderKey,
              contentJson: b.contentJson,
              plainText: Value(b.plainText),
              updatedAt: now,
            ),
            mode: InsertMode.insertOrReplace,
          );
        } else if (prev.type != b.type ||
            prev.orderKey != b.orderKey ||
            prev.contentJson != b.contentJson ||
            prev.parentBlockId != b.parentBlockId ||
            prev.mediaId != b.mediaId) {
          await (update(noteBlocksTable)..where((t) => t.id.equals(b.id)))
              .write(
            NoteBlocksTableCompanion(
              parentBlockId: Value(b.parentBlockId),
              mediaId: Value(b.mediaId),
              type: Value(b.type),
              orderKey: Value(b.orderKey),
              contentJson: Value(b.contentJson),
              plainText: Value(b.plainText),
              version: Value(prev.version + 1),
              updatedAt: Value(now),
            ),
          );
        }
        if (_isInkBlockType(b.type)) {
          await _saveInk(b, now);
        }
      }

      await (update(notesTable)..where((t) => t.id.equals(noteId))).write(
        NotesTableCompanion(
          previewText: Value(previewText),
          updatedAt: Value(now),
          hasDrawings: Value(
            blocks.any(
              (b) =>
                  b.type == 'drawing' ||
                  (b.type == 'canvas_drawing' && b.strokes.isNotEmpty) ||
                  (b.type == 'page_ink' && b.strokes.isNotEmpty),
            ),
          ),
          hasMedia: Value(
            blocks.any((b) => b.mediaId != null || b.type == 'video'),
          ),
        ),
      );
      await _setMediaRefs(
        noteId,
        blocks.map((b) => b.mediaId).whereType<String>().toSet(),
      );
      await db.reindexNoteFts(noteId);
      await db.enqueueOutbox(
        entityType: 'note_blocks',
        entityId: noteId,
        op: 'upsert',
        payload: {
          'note_id': noteId,
          'block_count': blocks.length,
          'updated_at': now,
        },
      );
    });
  }

  Future<void> moveNote({
    required String noteId,
    required String targetSubjectId,
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      final target = await (select(subjectsTable)
            ..where(
              (t) => t.id.equals(targetSubjectId) & t.deletedAt.isNull(),
            ))
          .getSingleOrNull();
      if (target == null) {
        throw StateError('A matéria de destino não existe ou está na lixeira.');
      }

      await (update(notesTable)..where((t) => t.id.equals(noteId))).write(
        NotesTableCompanion(
          subjectId: Value(targetSubjectId),
          folderId: const Value(null),
          updatedAt: Value(now),
        ),
      );
      await db.reindexNoteFts(noteId);
      await db.enqueueOutbox(
        entityType: 'note',
        entityId: noteId,
        op: 'upsert',
        payload: {
          'id': noteId,
          'subject_id': targetSubjectId,
          'updated_at': now,
        },
      );
    });
  }

  Future<void> _setMediaRefs(String noteId, Set<String> ids) async {
    await (delete(db.noteMediaRefsTable)..where((r) => r.noteId.equals(noteId)))
        .go();
    for (final id in ids) {
      await into(db.noteMediaRefsTable).insert(
        NoteMediaRefsTableCompanion.insert(noteId: noteId, mediaId: id),
      );
    }
  }

  Future<void> togglePinNote(String noteId, {required bool isPinned}) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await (update(notesTable)..where((t) => t.id.equals(noteId))).write(
      NotesTableCompanion(isPinned: Value(isPinned), updatedAt: Value(now)),
    );
  }

  /// Duplica a nota preservando blocos, traços, mídias e tags vinculadas.
  Future<String> duplicateNote(String sourceNoteId) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final newNoteId = _uuid.v7();

    await transaction(() async {
      final src = await (select(notesTable)
            ..where((t) => t.id.equals(sourceNoteId) & t.deletedAt.isNull()))
          .getSingle();

      await into(notesTable).insert(
        NotesTableCompanion.insert(
          id: newNoteId,
          subjectId: src.subjectId,
          folderId: Value(src.folderId),
          title: Value('${src.title} (cópia)'),
          previewText: Value(src.previewText),
          hasDrawings: Value(src.hasDrawings),
          hasMedia: Value(src.hasMedia),
          isPinned: const Value(false),
          createdAt: now,
          updatedAt: now,
        ),
      );

      final blocks = await _storedBlocks(sourceNoteId);
      final idMap = {for (final b in blocks) b.id: _uuid.v7()};
      for (final b in blocks) {
        await into(noteBlocksTable).insert(
          NoteBlocksTableCompanion.insert(
            id: idMap[b.id]!,
            noteId: newNoteId,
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
        if (_isInkBlockType(b.type)) {
          await customStatement(
            '''
            INSERT INTO drawing_strokes
              (id,block_id,z_index,tool_type,color_argb,base_width,opacity,min_x,min_y,max_x,max_y,point_count,points_blob,created_at,updated_at)
            SELECT ? || substr(id,length(block_id)+1), ?, z_index,tool_type,color_argb,base_width,opacity,
              min_x,min_y,max_x,max_y,point_count,points_blob,?,?
            FROM drawing_strokes WHERE block_id=? AND deleted_at IS NULL
            ''',
            [idMap[b.id]!, idMap[b.id]!, now, now, b.id],
          );
        }
      }

      await _setMediaRefs(
        newNoteId,
        blocks.map((b) => b.mediaId).whereType<String>().toSet(),
      );
      final links = await (select(noteTagsTable)
            ..where((t) => t.noteId.equals(sourceNoteId) & t.deletedAt.isNull()))
          .get();
      for (final link in links) {
        await into(noteTagsTable).insert(
          NoteTagsTableCompanion.insert(
            noteId: newNoteId,
            tagId: link.tagId,
            createdAt: now,
          ),
        );
      }
      await db.reindexNoteFts(newNoteId);
    });
    return newNoteId;
  }

  /// Move a nota para a lixeira (exclusão lógica) e remove do índice de busca.
  Future<void> deleteNote(String noteId) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      await db.removeNoteFromFts(noteId);
      await (update(notesTable)..where((t) => t.id.equals(noteId))).write(
        NotesTableCompanion(
          deletedAt: Value(now),
          deleteBatchId: const Value(null),
          updatedAt: Value(now),
        ),
      );
      await db.enqueueOutbox(
        entityType: 'note',
        entityId: noteId,
        op: 'delete',
        payload: {'id': noteId, 'deleted_at': now},
      );
    });
  }

  /// Restaura uma nota da lixeira. Se a matéria estiver na lixeira, restaura
  /// somente a matéria (sem restaurar outras notas excluídas em lote).
  Future<void> restoreNote(String noteId) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      final note = await (select(notesTable)
            ..where((t) => t.id.equals(noteId)))
          .getSingleOrNull();
      if (note == null) {
        throw StateError('Nota não encontrada na lixeira.');
      }

      final subject = await (select(subjectsTable)
            ..where((t) => t.id.equals(note.subjectId)))
          .getSingleOrNull();
      if (subject != null && subject.deletedAt != null) {
        await (update(subjectsTable)..where((t) => t.id.equals(subject.id)))
            .write(
          SubjectsTableCompanion(
            deletedAt: const Value(null),
            deleteBatchId: const Value(null),
            updatedAt: Value(now),
          ),
        );
      }

      await (update(notesTable)..where((t) => t.id.equals(noteId))).write(
        NotesTableCompanion(
          deletedAt: const Value(null),
          deleteBatchId: const Value(null),
          updatedAt: Value(now),
        ),
      );
      await db.reindexNoteFts(noteId);
      await db.enqueueOutbox(
        entityType: 'note',
        entityId: noteId,
        op: 'upsert',
        payload: {'id': noteId, 'deleted_at': null, 'updated_at': now},
      );
    });
  }

  /// Exclui definitivamente uma nota da lixeira (incluindo blocos, traços, tags e refs).
  Future<void> permanentlyDeleteNote(String noteId) async {
    await transaction(() async {
      await db.removeNoteFromFts(noteId);
      await (delete(db.noteMediaRefsTable)
            ..where((t) => t.noteId.equals(noteId)))
          .go();
      await (delete(noteTagsTable)..where((t) => t.noteId.equals(noteId))).go();
      await customStatement(
        'DELETE FROM drawing_strokes WHERE block_id IN '
        '(SELECT id FROM note_blocks WHERE note_id = ?)',
        [noteId],
      );
      await (delete(noteBlocksTable)..where((t) => t.noteId.equals(noteId)))
          .go();
      await (delete(notesTable)..where((t) => t.id.equals(noteId))).go();
      await db.purgeOrphanMediaMetadata();
    });
  }

  /// Esvazia toda a lixeira (notas e matérias excluídas) preservando dados ativos.
  Future<void> emptyTrash() async {
    await transaction(() async {
      final trashedNotes = await (select(notesTable)
            ..where((t) => t.deletedAt.isNotNull()))
          .get();
      for (final note in trashedNotes) {
        await db.removeNoteFromFts(note.id);
        await (delete(db.noteMediaRefsTable)
              ..where((t) => t.noteId.equals(note.id)))
            .go();
        await (delete(noteTagsTable)..where((t) => t.noteId.equals(note.id)))
            .go();
        await customStatement(
          'DELETE FROM drawing_strokes WHERE block_id IN '
          '(SELECT id FROM note_blocks WHERE note_id = ?)',
          [note.id],
        );
        await (delete(noteBlocksTable)..where((t) => t.noteId.equals(note.id)))
            .go();
      }
      await (delete(notesTable)..where((t) => t.deletedAt.isNotNull())).go();
      await (delete(subjectsTable)..where((t) => t.deletedAt.isNotNull())).go();
      await db.purgeOrphanMediaMetadata();
    });
  }

  Future<Map<String, List<TagEntity>>> _loadTagsForNoteIds(
    List<String> noteIds,
  ) async {
    if (noteIds.isEmpty) return const {};
    final placeholders = List.filled(noteIds.length, '?').join(', ');
    final rows = await customSelect(
      'SELECT nt.note_id, t.id, t.name, t.color_hex '
      'FROM note_tags nt INNER JOIN tags t ON t.id = nt.tag_id '
      'WHERE nt.note_id IN ($placeholders) AND nt.deleted_at IS NULL AND t.deleted_at IS NULL '
      'ORDER BY t.name COLLATE NOCASE ASC',
      variables: noteIds.map(Variable.withString).toList(),
    ).get();

    final map = <String, List<TagEntity>>{};
    for (final r in rows) {
      map.putIfAbsent(r.read<String>('note_id'), () => []).add(
        TagEntity(
          id: r.read<String>('id'),
          name: r.read<String>('name'),
          colorHex: r.read<String>('color_hex'),
        ),
      );
    }
    return map;
  }

  NoteEntity _mapRow(QueryRow r, List<TagEntity> tags) {
    final deletedEpoch = r.readNullable<int>('deleted_at');
    return NoteEntity(
      id: r.read<String>('id'),
      subjectId: r.read<String>('subject_id'),
      subjectName: r.read<String>('subject_name'),
      subjectColorHex: r.read<String>('subject_color_hex'),
      folderId: r.readNullable<String>('folder_id'),
      folderName: r.readNullable<String>('folder_name'),
      title: r.read<String>('title'),
      previewText: r.read<String>('preview_text'),
      hasDrawings: r.read<bool>('has_drawings'),
      hasMedia: r.read<bool>('has_media'),
      isPinned: r.read<bool>('is_pinned'),
      tags: tags,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        r.read<int>('created_at'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        r.read<int>('updated_at'),
        isUtc: true,
      ),
      deletedAt: deletedEpoch == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(deletedEpoch, isUtc: true),
      subjectDeleted: r.read<int>('subject_deleted') == 1,
    );
  }
}
