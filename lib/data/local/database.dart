import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'daos/note_dao.dart';
import 'daos/settings_dao.dart';
import 'daos/subject_dao.dart';
import 'daos/tag_and_search_dao.dart';
import 'tables/app_tables.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [
    SubjectsTable,
    FoldersTable,
    NotesTable,
    TagsTable,
    NoteTagsTable,
    NoteBlocksTable,
    DrawingStrokesTable,
    MediaAssetsTable,
    NoteMediaRefsTable,
    SyncOutboxTable,
    SyncStateTable,
    AppSettingsTable,
  ],
  daos: [
    SubjectDao,
    NoteDao,
    TagAndSearchDao,
    SettingsDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
      : super(executor ?? driftDatabase(name: 'study_notes_db'));

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createIndexesAndFts();
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(subjectsTable, subjectsTable.deleteBatchId);
        await m.addColumn(notesTable, notesTable.deleteBatchId);
        await _createTrashIndexes();
      }
      if (from < 3) {
        await m.createTable(foldersTable);
        await m.addColumn(notesTable, notesTable.folderId);
        await _createFolderIndexes();
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      // WAL melhora concorrência em disco; em bancos :memory: (testes) é ignorado.
      try {
        await customStatement('PRAGMA journal_mode = WAL');
      } catch (_) {}
    },
  );

  Future<void> _createIndexesAndFts() async {
    await customStatement('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_tags_name_unique_active
      ON tags(name COLLATE NOCASE)
      WHERE deleted_at IS NULL
    ''');

    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_notes_subject_active
      ON notes(subject_id, is_pinned DESC, updated_at DESC)
      WHERE deleted_at IS NULL
    ''');

    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_blocks_note_order
      ON note_blocks(note_id, order_key)
      WHERE deleted_at IS NULL
    ''');

    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_strokes_block_z
      ON drawing_strokes(block_id, z_index)
      WHERE deleted_at IS NULL
    ''');

    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_strokes_block_bounds
      ON drawing_strokes(block_id, min_y, max_y)
      WHERE deleted_at IS NULL
    ''');

    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_note_tags_tag
      ON note_tags(tag_id, note_id)
      WHERE deleted_at IS NULL
    ''');

    await _createTrashIndexes();
    await _createFolderIndexes();

    // Índice FTS5 com remoção de acentos para busca global instantânea em português.
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS notes_fts USING fts5(
        note_id UNINDEXED,
        subject_id UNINDEXED,
        title,
        body_text,
        tags_text,
        tokenize = 'unicode61 remove_diacritics 2'
      )
    ''');
  }

  Future<void> _createTrashIndexes() async {
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_subjects_deleted
      ON subjects(deleted_at DESC)
      WHERE deleted_at IS NOT NULL
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_notes_deleted
      ON notes(deleted_at DESC)
      WHERE deleted_at IS NOT NULL
    ''');
  }

  Future<void> _createFolderIndexes() async {
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_folders_subject_active
      ON folders(subject_id, sort_order)
      WHERE deleted_at IS NULL
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_notes_folder_active
      ON notes(folder_id)
      WHERE deleted_at IS NULL
    ''');
  }

  /// Remove registros órfãos de `note_media_refs` e `media_assets` após exclusões definitivas.
  Future<void> purgeOrphanMediaMetadata() async {
    await customStatement('''
      DELETE FROM note_media_refs
      WHERE note_id NOT IN (SELECT id FROM notes)
    ''');
    await customStatement('''
      DELETE FROM media_assets
      WHERE id NOT IN (SELECT media_id FROM note_media_refs)
    ''');
  }

  /// Atualiza o documento da nota na tabela virtual FTS5 de forma transacional.
  Future<void> reindexNoteFts(String noteId) async {
    await customStatement(
      'DELETE FROM notes_fts WHERE note_id = ?',
      [noteId],
    );

    final note = await (select(notesTable)
          ..where((t) => t.id.equals(noteId) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (note == null) return;

    final blocks = await (select(noteBlocksTable)
          ..where((t) => t.noteId.equals(noteId) & t.deletedAt.isNull())
          ..orderBy([(t) => OrderingTerm.asc(t.orderKey)]))
        .get();

    final bodyText = blocks
        .map((b) => b.plainText.trim())
        .where((text) => text.isNotEmpty)
        .join('\n');

    final tagRows = await customSelect(
      '''
      SELECT t.name
      FROM tags t
      INNER JOIN note_tags nt ON nt.tag_id = t.id
      WHERE nt.note_id = ? AND nt.deleted_at IS NULL AND t.deleted_at IS NULL
      ORDER BY t.name COLLATE NOCASE ASC
      ''',
      variables: [Variable.withString(noteId)],
    ).get();

    final tagsText = tagRows
        .map((r) => r.read<String>('name'))
        .join(' ');

    await customStatement(
      '''
      INSERT INTO notes_fts(note_id, subject_id, title, body_text, tags_text)
      VALUES (?, ?, ?, ?, ?)
      ''',
      [note.id, note.subjectId, note.title, bodyText, tagsText],
    );
  }

  /// Remove a nota do índice FTS5 (usado em soft delete).
  Future<void> removeNoteFromFts(String noteId) async {
    await customStatement(
      'DELETE FROM notes_fts WHERE note_id = ?',
      [noteId],
    );
  }

  /// Registra mutação no outbox local para a sincronização da Fase 4.
  Future<void> enqueueOutbox({
    required String entityType,
    required String entityId,
    required String op,
    required Map<String, Object?> payload,
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await into(syncOutboxTable).insert(
      SyncOutboxTableCompanion.insert(
        entityType: entityType,
        entityId: entityId,
        op: op,
        payloadJson: jsonEncode(payload),
        hlc: '$now:local',
        createdAt: now,
      ),
    );
  }
}
