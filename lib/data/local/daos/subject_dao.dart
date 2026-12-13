import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/fractional_index.dart';
import '../../../features/subjects/domain/subject_entity.dart';
import '../database.dart';
import '../tables/app_tables.dart';

part 'subject_dao.g.dart';

@DriftAccessor(tables: [SubjectsTable, NotesTable, SyncOutboxTable])
class SubjectDao extends DatabaseAccessor<AppDatabase> with _$SubjectDaoMixin {
  SubjectDao(super.db);

  static const Uuid _uuid = Uuid();

  static const String _activeSelect = '''
    SELECT s.id, s.name, s.color_hex, s.icon_key, s.sort_order, s.is_archived,
           s.created_at, s.updated_at, s.deleted_at, s.delete_batch_id,
           COUNT(n.id) AS note_count
    FROM subjects s
    LEFT JOIN notes n ON n.subject_id = s.id AND n.deleted_at IS NULL
  ''';

  Stream<List<SubjectEntity>> watchSubjects({bool archived = false}) {
    return customSelect(
      '$_activeSelect WHERE s.deleted_at IS NULL AND s.is_archived = ? '
      'GROUP BY s.id ORDER BY s.sort_order ASC, s.created_at ASC',
      variables: [Variable.withBool(archived)],
      readsFrom: {subjectsTable, notesTable},
    ).watch().map((rows) => rows.map(_mapRow).toList());
  }

  Stream<List<SubjectEntity>> watchAllSubjects() {
    return customSelect(
      '$_activeSelect WHERE s.deleted_at IS NULL '
      'GROUP BY s.id ORDER BY s.is_archived ASC, s.sort_order ASC',
      readsFrom: {subjectsTable, notesTable},
    ).watch().map((rows) => rows.map(_mapRow).toList());
  }

  Stream<SubjectEntity?> watchSubjectById(String id) {
    return customSelect(
      '$_activeSelect WHERE s.id = ? AND s.deleted_at IS NULL GROUP BY s.id',
      variables: [Variable.withString(id)],
      readsFrom: {subjectsTable, notesTable},
    ).watchSingleOrNull().map((row) => row == null ? null : _mapRow(row));
  }

  /// Observa matérias na lixeira, contando quantas notas foram excluídas no mesmo lote.
  Stream<List<SubjectEntity>> watchTrashedSubjects() {
    return customSelect(
      '''
      SELECT s.id, s.name, s.color_hex, s.icon_key, s.sort_order, s.is_archived,
             s.created_at, s.updated_at, s.deleted_at, s.delete_batch_id,
             COUNT(n.id) AS note_count
      FROM subjects s
      LEFT JOIN notes n
        ON n.subject_id = s.id
       AND n.deleted_at IS NOT NULL
       AND s.delete_batch_id IS NOT NULL
       AND n.delete_batch_id = s.delete_batch_id
      WHERE s.deleted_at IS NOT NULL
      GROUP BY s.id
      ORDER BY s.deleted_at DESC
      ''',
      readsFrom: {subjectsTable, notesTable},
    ).watch().map((rows) => rows.map(_mapRow).toList());
  }

  Future<SubjectEntity> createSubject({
    required String name,
    required String colorHex,
    required String iconKey,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('O nome da matéria não pode ser vazio.');
    }

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final id = _uuid.v7();

    return transaction(() async {
      final last = await (select(subjectsTable)
            ..where((t) => t.deletedAt.isNull())
            ..orderBy([(t) => OrderingTerm.desc(t.sortOrder)])
            ..limit(1))
          .getSingleOrNull();
      final sortOrder = FractionalIndex.between(last?.sortOrder, null);

      await into(subjectsTable).insert(
        SubjectsTableCompanion.insert(
          id: id,
          name: trimmed,
          colorHex: colorHex,
          iconKey: iconKey,
          sortOrder: sortOrder,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.enqueueOutbox(
        entityType: 'subject',
        entityId: id,
        op: 'upsert',
        payload: {
          'id': id,
          'name': trimmed,
          'color_hex': colorHex,
          'icon_key': iconKey,
        },
      );

      final ts = DateTime.fromMillisecondsSinceEpoch(now, isUtc: true);
      return SubjectEntity(
        id: id,
        name: trimmed,
        colorHex: colorHex,
        iconKey: iconKey,
        sortOrder: sortOrder,
        isArchived: false,
        noteCount: 0,
        createdAt: ts,
        updatedAt: ts,
      );
    });
  }

  Future<void> updateSubject({
    required String id,
    required String name,
    required String colorHex,
    required String iconKey,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('O nome da matéria não pode ser vazio.');
    }

    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      final updated =
          await (update(subjectsTable)..where((t) => t.id.equals(id))).write(
        SubjectsTableCompanion(
          name: Value(trimmed),
          colorHex: Value(colorHex),
          iconKey: Value(iconKey),
          updatedAt: Value(now),
        ),
      );
      if (updated == 0) {
        throw StateError('Matéria não encontrada.');
      }
      await db.enqueueOutbox(
        entityType: 'subject',
        entityId: id,
        op: 'upsert',
        payload: {
          'id': id,
          'name': trimmed,
          'color_hex': colorHex,
          'icon_key': iconKey,
        },
      );
    });
  }

  Future<void> setArchived(String id, {required bool archived}) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction(() async {
      await (update(subjectsTable)..where((t) => t.id.equals(id))).write(
        SubjectsTableCompanion(
          isArchived: Value(archived),
          updatedAt: Value(now),
        ),
      );
      await db.enqueueOutbox(
        entityType: 'subject',
        entityId: id,
        op: 'upsert',
        payload: {'id': id, 'is_archived': archived, 'updated_at': now},
      );
    });
  }

  /// Envia a matéria e suas notas ativas para a lixeira em um lote identificável.
  /// Notas já presentes na lixeira mantêm o estado anterior e não entram no lote.
  Future<void> deleteSubject(String id) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final batchId = _uuid.v7();

    await transaction(() async {
      final activeNotes = await (select(notesTable)
            ..where((t) => t.subjectId.equals(id) & t.deletedAt.isNull()))
          .get();
      for (final note in activeNotes) {
        await db.removeNoteFromFts(note.id);
      }

      await (update(notesTable)
            ..where((t) => t.subjectId.equals(id) & t.deletedAt.isNull()))
          .write(
        NotesTableCompanion(
          deletedAt: Value(now),
          deleteBatchId: Value(batchId),
          updatedAt: Value(now),
        ),
      );

      await (update(subjectsTable)..where((t) => t.id.equals(id))).write(
        SubjectsTableCompanion(
          deletedAt: Value(now),
          deleteBatchId: Value(batchId),
          updatedAt: Value(now),
        ),
      );

      await db.enqueueOutbox(
        entityType: 'subject',
        entityId: id,
        op: 'delete',
        payload: {'id': id, 'deleted_at': now, 'delete_batch_id': batchId},
      );
    });
  }

  /// Restaura uma matéria da lixeira e somente as notas excluídas junto com ela.
  Future<void> restoreSubject(String id) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;

    await transaction(() async {
      final subject = await (select(subjectsTable)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (subject == null) {
        throw StateError('Matéria não encontrada na lixeira.');
      }

      await (update(subjectsTable)..where((t) => t.id.equals(id))).write(
        SubjectsTableCompanion(
          deletedAt: const Value(null),
          deleteBatchId: const Value(null),
          updatedAt: Value(now),
        ),
      );

      final batchId = subject.deleteBatchId;
      if (batchId != null) {
        final batchNotes = await (select(notesTable)
              ..where(
                (t) =>
                    t.subjectId.equals(id) &
                    t.deletedAt.isNotNull() &
                    t.deleteBatchId.equals(batchId),
              ))
            .get();

        await (update(notesTable)
              ..where(
                (t) =>
                    t.subjectId.equals(id) &
                    t.deletedAt.isNotNull() &
                    t.deleteBatchId.equals(batchId),
              ))
            .write(
          NotesTableCompanion(
            deletedAt: const Value(null),
            deleteBatchId: const Value(null),
            updatedAt: Value(now),
          ),
        );

        for (final note in batchNotes) {
          await db.reindexNoteFts(note.id);
        }
      }

      await db.enqueueOutbox(
        entityType: 'subject',
        entityId: id,
        op: 'upsert',
        payload: {'id': id, 'deleted_at': null, 'updated_at': now},
      );
    });
  }

  /// Remove definitivamente a matéria e seus dados dependentes.
  Future<void> permanentlyDeleteSubject(String id) async {
    await transaction(() async {
      final notes = await (select(notesTable)
            ..where((t) => t.subjectId.equals(id)))
          .get();
      for (final note in notes) {
        await db.removeNoteFromFts(note.id);
        await (delete(db.noteMediaRefsTable)
              ..where((t) => t.noteId.equals(note.id)))
            .go();
        await (delete(db.noteTagsTable)..where((t) => t.noteId.equals(note.id)))
            .go();
        await customStatement(
          'DELETE FROM drawing_strokes WHERE block_id IN '
          '(SELECT id FROM note_blocks WHERE note_id = ?)',
          [note.id],
        );
        await (delete(db.noteBlocksTable)
              ..where((t) => t.noteId.equals(note.id)))
            .go();
      }
      await (delete(notesTable)..where((t) => t.subjectId.equals(id))).go();
      await (delete(subjectsTable)..where((t) => t.id.equals(id))).go();
      await db.purgeOrphanMediaMetadata();
    });
  }

  SubjectEntity _mapRow(QueryRow row) {
    final deletedEpoch = row.readNullable<int>('deleted_at');
    return SubjectEntity(
      id: row.read<String>('id'),
      name: row.read<String>('name'),
      colorHex: row.read<String>('color_hex'),
      iconKey: row.read<String>('icon_key'),
      sortOrder: row.read<String>('sort_order'),
      isArchived: row.read<bool>('is_archived'),
      noteCount: row.read<int>('note_count'),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('created_at'),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('updated_at'),
        isUtc: true,
      ),
      deletedAt: deletedEpoch == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(deletedEpoch, isUtc: true),
      deleteBatchId: row.readNullable<String>('delete_batch_id'),
    );
  }
}
