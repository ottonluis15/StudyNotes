import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/export/export_note.dart';
import 'package:study_notes/features/editor/export/markdown_export.dart';
import 'package:study_notes/features/editor/export/pdf_export.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';

class _Picker extends FilePicker {
  String? name;
  Uint8List? contents;
  @override
  Future<String?> saveFile(
      {String? dialogTitle,
      String? fileName,
      String? initialDirectory,
      FileType type = FileType.any,
      List<String>? allowedExtensions,
      Uint8List? bytes,
      bool lockParentWindow = false}) async {
    name = fileName;
    contents = bytes;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late String id;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final subject = await db.subjectDao
        .createSubject(name: 'Física', colorHex: '#112233', iconKey: 'book');
    id = await db.noteDao.createNote(subjectId: subject.id);
  });
  tearDown(() => db.close());

  test(
      'exporta nota multimodal na ordem do editor, com arquivos portáteis e PDF paginado',
      () async {
    final dir = await Directory.systemTemp.createTemp('study-export-');
    addTearDown(() => dir.delete(recursive: true));
    final images = NoteImages(db, directory: () async => dir);
    final image = await images.import(
        base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGOQd1gFRAwQCgAa3gQl/EwwKwAAAABJRU5ErkJggg=='),
        'figura.png');
    final stroke = InkStroke('s1', 'pen', 0xff223344, 4,
        [const InkPoint(Offset(40, 50), 0.8, 0.2, 0.1)]);
    final doc = Document(
        root: Node(type: PageBlockKeys.type, children: [
      Node(type: 'heading', attributes: {
        'level': 1,
        'delta': [
          {
            'insert': 'Revisão',
            'attributes': {'bold': true}
          }
        ]
      }),
      Node(type: 'todo_list', attributes: {
        'checked': true,
        'delta': [
          {'insert': 'Praticar'}
        ]
      }),
      Node(
          type: 'code',
          attributes: {'language': 'dart', 'code': 'print("ok");'}),
      Node(
          type: 'study_image',
          attributes: {'mediaId': image, 'name': 'figura.png'}),
      Node(type: drawingNodeType, attributes: {
        'ink': [stroke.attributes]
      }),
      Node(
          type: 'study_video',
          attributes: {'url': 'https://vimeo.com/123456789#t=72s'}),
      paragraphNode(
          text: List.filled(180, 'Aceleração e movimento.').join('\n')),
    ]));
    final mapped = DocumentMapper.toBlockWriteModels(doc);
    await db.noteDao.updateNoteTitle(id, 'Física / prova');
    await db.noteDao.saveNoteBlocks(
        noteId: id, blocks: mapped.blocks, previewText: mapped.previewText);
    final note = await ExportNote.load(db, images, id);
    final md = exportMarkdown(note);
    expect(md.name, 'Física _ prova.zip');
    final zip = ZipDecoder().decodeBytes(md.bytes);
    final body = utf8.decode(zip.findFile('Física _ prova.md')!.content);
    expect(body, contains('## **Revisão**'));
    expect(body, contains('- [x] Praticar'));
    expect(body, contains('print("ok");'));
    expect(body, contains('https://vimeo.com/123456789#t=72s'));
    expect(note.assets.length, 2);
    for (final key in note.assets.keys) {
      expect(body, contains('($key)'));
      expect(zip.findFile(key)!.content.take(4), [137, 80, 78, 71]);
    }
    final pdf = await exportPdf(note);
    final structure = latin1.decode(pdf.bytes);
    expect(structure, startsWith('%PDF-'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(structure).length,
        greaterThan(1));
    expect(structure, contains('/Subtype/Image'));
    expect(structure, contains('https://vimeo.com/123456789#t=72s'));
  });

  testWidgets('menu exporta título recém-digitado para Markdown simples',
      (tester) async {
    final picker = _Picker();
    FilePicker.platform = picker;
    await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
            localizationsDelegates: [AppFlowyEditorLocalizations.delegate],
            home: Scaffold(body: NoteEditorPane(noteId: id)))));
    await tester.pumpAndSettle();
    final input = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Título da nota');
    await tester.enterText(input, 'Resumo de química');
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exportar Markdown'));
    await tester.pumpAndSettle();
    expect(picker.name, 'Resumo de química.md');
    expect(utf8.decode(picker.contents!), startsWith('# Resumo de química'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
