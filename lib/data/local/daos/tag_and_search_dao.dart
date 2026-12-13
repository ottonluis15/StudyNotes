import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../features/search/domain/search_result.dart';
import '../../../features/tags/domain/tag_entity.dart';
import '../database.dart';
import '../tables/app_tables.dart';

part 'tag_and_search_dao.g.dart';

@DriftAccessor(
  tables: [TagsTable, NoteTagsTable, NotesTable, SubjectsTable, SyncOutboxTable],
)
class TagAndSearchDao extends DatabaseAccessor<AppDatabase>
    with _$TagAndSearchDaoMixin {
  TagAndSearchDao(super.db);

  static const Uuid _uuid = Uuid();

  Stream<List<TagEntity>> watchAllTags() {
    return customSelect(
      'SELECT t.id, t.name, t.color_hex, '
      'COUNT(DISTINCT CASE WHEN s.id IS NOT NULL THEN n.id END) AS note_count '
      'FROM tags t '
      'LEFT JOIN note_tags nt ON nt.tag_id = t.id AND nt.deleted_at IS NULL '
      'LEFT JOIN notes n ON n.id = nt.note_id AND n.deleted_at IS NULL '
      'LEFT JOIN subjects s ON s.id = n.subject_id AND s.deleted_at IS NULL '
      'WHERE t.deleted_at IS NULL '
      'GROUP BY t.id ORDER BY t.name COLLATE NOCASE ASC',
      readsFrom: {tagsTable, noteTagsTable, notesTable, subjectsTable},
    ).watch().map((rows) => rows.map(_mapTag).toList());
  }

  Stream<List<TagEntity>> watchTagsForSubject(String subjectId) {
    return customSelect(
      'SELECT t.id, t.name, t.color_hex, COUNT(DISTINCT n.id) AS note_count '
      'FROM tags t '
      'INNER JOIN note_tags nt ON nt.tag_id = t.id AND nt.deleted_at IS NULL '
      'INNER JOIN notes n ON n.id = nt.note_id AND n.deleted_at IS NULL '
      'INNER JOIN subjects s ON s.id = n.subject_id AND s.deleted_at IS NULL '
      'WHERE t.deleted_at IS NULL AND n.subject_id = ? '
      'GROUP BY t.id ORDER BY t.name COLLATE NOCASE ASC',
      variables: [Variable.withString(subjectId)],
      readsFrom: {tagsTable, noteTagsTable, notesTable, subjectsTable},
    ).watch().map((rows) => rows.map(_mapTag).toList());
  }

  Future<TagEntity> createTag({
    required String name,
    required String colorHex,
  }) async {
    final normalized = _normalizeTagName(name);
    if (normalized.isEmpty) {
      throw ArgumentError('O nome da tag não pode ser vazio.');
    }

    final existing = await customSelect(
      'SELECT id FROM tags '
      'WHERE name = ? COLLATE NOCASE AND deleted_at IS NULL LIMIT 1',
      variables: [Variable.withString(normalized)],
    ).getSingleOrNull();
    if (existing != null) {
      throw StateError('Já existe uma tag com o nome "$normalized".');
    }

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final id = _uuid.v7();
    await transaction(() async {
      await into(tagsTable).insert(
        TagsTableCompanion.insert(
          id: id,
          name: normalized,
          colorHex: colorHex,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.enqueueOutbox(
        entityType: 'tag',
        entityId: id,
        op: 'upsert',
        payload: {'name': normalized, 'colorHex': colorHex},
      );
    });
    return TagEntity(id: id, name: normalized, colorHex: colorHex);
  }

  Future<void> updateTag({
    required String id,
    required String name,
    required String colorHex,
  }) async {
    final normalized = _normalizeTagName(name);
    if (normalized.isEmpty) {
      throw ArgumentError('O nome da tag não pode ser vazio.');
    }

    final dup = await customSelect(
      'SELECT id FROM tags '
      'WHERE name = ? COLLATE NOCASE AND deleted_at IS NULL AND id != ? LIMIT 1',
      variables: [Variable.withString(normalized), Variable.withString(id)],
    ).getSingleOrNull();
    if (dup != null) {
      throw StateError('Já existe outra tag com o nome "$normalized".');
    }

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      await (update(tagsTable)..where((t) => t.id.equals(id))).write(
        TagsTableCompanion(
          name: Value(normalized),
          colorHex: Value(colorHex),
          updatedAt: Value(now),
        ),
      );
      final links = await (select(noteTagsTable)
            ..where((t) => t.tagId.equals(id) & t.deletedAt.isNull()))
          .get();
      for (final link in links) {
        await db.reindexNoteFts(link.noteId);
      }
      await db.enqueueOutbox(
        entityType: 'tag',
        entityId: id,
        op: 'upsert',
        payload: {'name': normalized, 'colorHex': colorHex},
      );
    });
  }

  Future<void> deleteTag(String id) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      final links = await (select(noteTagsTable)
            ..where((t) => t.tagId.equals(id) & t.deletedAt.isNull()))
          .get();
      await (update(noteTagsTable)..where((t) => t.tagId.equals(id)))
          .write(NoteTagsTableCompanion(deletedAt: Value(now)));
      await (update(tagsTable)..where((t) => t.id.equals(id))).write(
        TagsTableCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      for (final link in links) {
        await db.reindexNoteFts(link.noteId);
      }
      await db.enqueueOutbox(
        entityType: 'tag',
        entityId: id,
        op: 'delete',
        payload: {'deletedAt': now},
      );
    });
  }

  Future<void> setNoteTags({
    required String noteId,
    required Set<String> tagIds,
  }) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      final current = await (select(noteTagsTable)
            ..where((t) => t.noteId.equals(noteId)))
          .get();
      final byTagId = {for (final r in current) r.tagId: r};

      for (final row in current) {
        if (!tagIds.contains(row.tagId) && row.deletedAt == null) {
          await (update(noteTagsTable)
                ..where(
                  (t) => t.noteId.equals(noteId) & t.tagId.equals(row.tagId),
                ))
              .write(NoteTagsTableCompanion(deletedAt: Value(now)));
        }
      }
      for (final tagId in tagIds) {
        final existing = byTagId[tagId];
        if (existing == null) {
          await into(noteTagsTable).insert(
            NoteTagsTableCompanion.insert(
              noteId: noteId,
              tagId: tagId,
              createdAt: now,
            ),
          );
        } else if (existing.deletedAt != null) {
          await (update(noteTagsTable)
                ..where((t) => t.noteId.equals(noteId) & t.tagId.equals(tagId)))
              .write(const NoteTagsTableCompanion(deletedAt: Value(null)));
        }
      }
      await (update(notesTable)..where((t) => t.id.equals(noteId)))
          .write(NotesTableCompanion(updatedAt: Value(now)));
      await db.reindexNoteFts(noteId);
      await db.enqueueOutbox(
        entityType: 'note_tags',
        entityId: noteId,
        op: 'replace',
        payload: {'tagIds': tagIds.toList()},
      );
    });
  }

  /// Busca global FTS5 por título, conteúdo e tags com filtros combináveis.
  Future<List<SearchResult>> searchNotes({
    required String query,
    String? subjectId,
    Set<String> tagIds = const {},
    bool includeArchived = false,
  }) async {
    final rawTrimmed = query.trim();
    final ftsQuery = _buildSafeFtsQuery(rawTrimmed);
    // Consulta composta apenas por símbolos sem termos pesquisáveis retorna vazio.
    if (rawTrimmed.isNotEmpty && ftsQuery.isEmpty) {
      return const [];
    }

    final where = <String>['n.deleted_at IS NULL', 's.deleted_at IS NULL'];
    final vars = <Variable<Object>>[];

    if (!includeArchived) where.add('s.is_archived = 0');
    if (subjectId != null) {
      where.add('n.subject_id = ?');
      vars.add(Variable.withString(subjectId));
    }
    for (final tagId in tagIds) {
      where.add(
        'EXISTS (SELECT 1 FROM note_tags nt '
        'WHERE nt.note_id = n.id AND nt.tag_id = ? AND nt.deleted_at IS NULL)',
      );
      vars.add(Variable.withString(tagId));
    }

    final List<QueryRow> rows;
    if (ftsQuery.isEmpty) {
      rows = await customSelect(
        'SELECT n.id AS note_id, n.subject_id, s.name AS subject_name, '
        's.color_hex AS subject_color_hex, n.title, '
        'n.preview_text AS snippet, n.updated_at '
        'FROM notes n INNER JOIN subjects s ON s.id = n.subject_id '
        'WHERE ${where.join(' AND ')} ORDER BY n.updated_at DESC LIMIT 50',
        variables: vars,
      ).get();
    } else {
      rows = await customSelect(
        'SELECT n.id AS note_id, n.subject_id, s.name AS subject_name, '
        's.color_hex AS subject_color_hex, n.title, '
        'CASE '
        "  WHEN instr(snippet(notes_fts, 3, '«', '»', '…', 14), '«') > 0 "
        "    THEN snippet(notes_fts, 3, '«', '»', '…', 14) "
        "  WHEN instr(snippet(notes_fts, 4, '«', '»', '…', 10), '«') > 0 "
        "    THEN 'Tag: ' || snippet(notes_fts, 4, '«', '»', '…', 10) "
        '  ELSE n.preview_text '
        'END AS snippet, '
        'n.updated_at '
        'FROM notes_fts '
        'INNER JOIN notes n ON n.id = notes_fts.note_id '
        'INNER JOIN subjects s ON s.id = n.subject_id '
        'WHERE notes_fts MATCH ? AND ${where.join(' AND ')} '
        'ORDER BY bm25(notes_fts, 0.0, 0.0, 5.0, 1.0, 3.0), '
        'n.updated_at DESC LIMIT 50',
        variables: [Variable.withString(ftsQuery), ...vars],
      ).get();
    }

    return _attachSearchTags(rows);
  }

  Future<List<SearchResult>> _attachSearchTags(List<QueryRow> rows) async {
    if (rows.isEmpty) return const [];
    final noteIds = rows.map((r) => r.read<String>('note_id')).toList();
    final placeholders = List.filled(noteIds.length, '?').join(', ');

    final tagRows = await customSelect(
      'SELECT nt.note_id, t.id, t.name, t.color_hex '
      'FROM note_tags nt '
      'INNER JOIN tags t ON t.id = nt.tag_id '
      'WHERE nt.note_id IN ($placeholders) '
      '  AND nt.deleted_at IS NULL AND t.deleted_at IS NULL '
      'ORDER BY t.name COLLATE NOCASE ASC',
      variables: noteIds.map(Variable.withString).toList(),
    ).get();

    final tagsByNote = <String, List<TagEntity>>{};
    for (final row in tagRows) {
      final noteId = row.read<String>('note_id');
      tagsByNote.putIfAbsent(noteId, () => []).add(
            TagEntity(
              id: row.read<String>('id'),
              name: row.read<String>('name'),
              colorHex: row.read<String>('color_hex'),
            ),
          );
    }

    return rows.map((r) {
      final noteId = r.read<String>('note_id');
      return SearchResult(
        noteId: noteId,
        subjectId: r.read<String>('subject_id'),
        subjectName: r.read<String>('subject_name'),
        subjectColorHex: r.read<String>('subject_color_hex'),
        title: r.read<String>('title'),
        snippet: r.read<String>('snippet'),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          r.read<int>('updated_at'),
          isUtc: true,
        ),
        tags: tagsByNote[noteId] ?? const [],
      );
    }).toList();
  }

  /// Remove prefixos '#' repetidos e espaços extras ao criar/editar uma tag.
  String _normalizeTagName(String raw) =>
      raw.trim().replaceFirst(RegExp(r'^#+'), '').trim();

  /// Sanitiza o termo digitado para FTS5, suportando prefixos `#tag` e acentos.
  String _buildSafeFtsQuery(String raw) {
    return raw
        .trim()
        .split(RegExp(r'[^\p{L}\p{N}_]+', unicode: true))
        .where((t) => t.isNotEmpty)
        .map((t) => '"$t"*')
        .join(' ');
  }

  TagEntity _mapTag(QueryRow r) => TagEntity(
        id: r.read<String>('id'),
        name: r.read<String>('name'),
        colorHex: r.read<String>('color_hex'),
        noteCount: r.read<int>('note_count'),
      );
}
