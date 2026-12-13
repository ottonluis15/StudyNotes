import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/settings/application/local_backup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppDatabase source, target;
  late NoteImages originals, copies;
  late LocalBackup exporter, importer;
  late File backup;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('study-backup-test-');
    source = AppDatabase(NativeDatabase.memory());
    target = AppDatabase(NativeDatabase.memory());
    originals = NoteImages(source,
        directory: () async => Directory('${dir.path}/original'));
    copies = NoteImages(target,
        directory: () async => Directory('${dir.path}/restored'));
    exporter = LocalBackup(source, originals);
    importer = LocalBackup(target, copies);
    backup = File('${dir.path}/example.studybackup');
  });
  tearDown(() async {
    await source.close();
    await target.close();
    await dir.delete(recursive: true);
  });

  test(
      'restaura texto, imagem offline, desenho, vídeo, tags, busca e preferências em outro banco',
      () async {
    final subject = await source.subjectDao
        .createSubject(name: 'Física', colorHex: '#334455', iconKey: 'book');
    final note = await source.noteDao.createNote(subjectId: subject.id);
    final tag = await source.tagAndSearchDao
        .createTag(name: 'Revisão', colorHex: '#333333');
    await source.tagAndSearchDao.setNoteTags(noteId: note, tagIds: {tag.id});
    final image = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j1p8AAAAASUVORK5CYII=');
    final mediaId = await originals.import(image, 'figura.png');
    final stroke = InkStroke('stroke-1', 'pen', 0xff123456, 3,
        [InkPoint(const Offset(15, 20), 0.5, 0.2, 0.4)]);
    final mapped = DocumentMapper.toBlockWriteModels(Document(
        root: Node(type: PageBlockKeys.type, children: [
      paragraphNode(text: 'Aceleração'),
      Node(
          type: 'study_image',
          attributes: {'mediaId': mediaId, 'name': 'figura.png'}),
      Node(type: drawingNodeType, attributes: {
        'ink': [stroke.attributes]
      }),
      Node(
          type: 'study_video',
          attributes: {'url': 'https://vimeo.com/123456789#t=72s'}),
    ])));
    await source.noteDao.saveNoteBlocks(
        noteId: note, blocks: mapped.blocks, previewText: mapped.previewText);
    await source.settingsDao.setSetting('theme_mode', 'dark');
    await target.subjectDao
        .createSubject(name: 'Antiga', colorHex: '#123456', iconKey: 'book');
    await exporter.create(backup);
    await (await originals.file(mediaId)).delete();
    for (var i = 0; i < 2; i++) {
      await importer.restore(backup);
      expect((await target.select(target.subjectsTable).get()).single.name,
          'Física');
      expect((await target.select(target.noteTagsTable).get()).single.tagId,
          tag.id);
      expect(await target.settingsDao.getSetting('theme_mode'), 'dark');
      expect(await (await copies.file(mediaId)).readAsBytes(), image);
      final blocks = await target.noteDao.getBlocksForNote(note);
      expect(blocks.map((b) => b.type),
          ['paragraph', 'image', 'drawing', 'video']);
      expect(jsonDecode(blocks[2].contentJson)['ink'], [stroke.attributes]);
      expect(blocks[3].plainText, contains('t=72s'));
      expect(
          (await target
                  .customSelect(
                      "SELECT note_id FROM notes_fts WHERE notes_fts MATCH 'aceleracao'")
                  .getSingle())
              .data['note_id'],
          note);
    }
  });

  test('backup danificado ou estruturalmente inválido preserva o banco atual',
      () async {
    await exporter.create(backup);
    await target.settingsDao.setSetting('theme_mode', 'light');
    final data = await backup.readAsBytes();
    final damaged = Uint8List.fromList(data)..[24] ^= 1;
    await backup.writeAsBytes(damaged);
    await expectLater(importer.restore(backup), throwsFormatException);
    // Soma correta, mas falta parte da última tabela: testa rollback após o DELETE.
    final truncated = data.sublist(0, data.length - 39);
    await backup
        .writeAsBytes([...truncated, ...sha256.convert(truncated).bytes]);
    await expectLater(importer.restore(backup), throwsFormatException);
    expect(await target.settingsDao.getSetting('theme_mode'), 'light');
  });
}
