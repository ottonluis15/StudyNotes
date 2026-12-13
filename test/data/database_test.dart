import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/data/local/daos/note_dao.dart';
import 'package:study_notes/data/local/database.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('CRUD de matérias, arquivamento e contagem de notas', () async {
    final calc = await db.subjectDao.createSubject(
      name: 'Cálculo I',
      colorHex: '#4F46E5',
      iconKey: 'calculator',
    );
    expect(calc.noteCount, 0);

    await db.noteDao.createNote(subjectId: calc.id, title: 'Limites');

    final active = await db.subjectDao.watchSubjects(archived: false).first;
    expect(active.length, 1);
    expect(active.first.noteCount, 1);

    await db.subjectDao.setArchived(calc.id, archived: true);
    final archived = await db.subjectDao.watchSubjects(archived: true).first;
    expect(archived.length, 1);
    expect(archived.first.isArchived, isTrue);

    await db.subjectDao.deleteSubject(calc.id);
    final remaining = await db.subjectDao.watchAllSubjects().first;
    expect(remaining, isEmpty);
  });

  test('duplicação, movimentação entre matérias e busca global FTS5 sem acentos', () async {
    final physics = await db.subjectDao.createSubject(
      name: 'Física',
      colorHex: '#2563EB',
      iconKey: 'atom',
    );
    final math = await db.subjectDao.createSubject(
      name: 'Matemática',
      colorHex: '#059669',
      iconKey: 'calculator',
    );

    final noteId = await db.noteDao.createNote(
      subjectId: physics.id,
      title: 'Cinemática Vetorial',
    );

    await db.noteDao.saveNoteBlocks(
      noteId: noteId,
      previewText: 'Aceleração centrípeta e movimento circular uniforme.',
      blocks: [
        NoteBlockWriteModel(
          id: 'block-1',
          type: 'paragraph',
          orderKey: 'V',
          contentJson: jsonEncode({'delta': [{'insert': 'Aceleração centrípeta'}]}),
          plainText: 'Aceleração centrípeta e movimento circular uniforme.',
        ),
      ],
    );

    final tag = await db.tagAndSearchDao.createTag(
      name: 'Revisão',
      colorHex: '#D97706',
    );
    await db.tagAndSearchDao.setNoteTags(noteId: noteId, tagIds: {tag.id});

    // Busca sem acento no conteúdo e na tag (remove_diacritics 2).
    final byBody = await db.tagAndSearchDao.searchNotes(query: 'aceleracao');
    expect(byBody.length, 1);
    expect(byBody.first.noteId, noteId);

    final byTag = await db.tagAndSearchDao.searchNotes(query: 'revisao');
    expect(byTag.length, 1);
    expect(byTag.first.noteId, noteId);

    // Duplicação preserva blocos e tags.
    final copyId = await db.noteDao.duplicateNote(noteId);
    final copy = await db.noteDao.watchNoteById(copyId).first;
    expect(copy, isNotNull);
    expect(copy!.title, 'Cinemática Vetorial (cópia)');
    expect(copy.tags.map((t) => t.id), contains(tag.id));

    // Movimentação entre matérias.
    await db.noteDao.moveNote(noteId: copyId, targetSubjectId: math.id);
    final moved = await db.noteDao.watchNoteById(copyId).first;
    expect(moved!.subjectId, math.id);
  });
}
