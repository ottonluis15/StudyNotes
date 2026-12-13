import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/application/video_link.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normaliza links e conserva o tempo ao reabrir a nota', () {
    final yt = VideoLink.parse('https://youtu.be/dQw4w9WgXcQ?t=1m30s')!;
    expect(yt.embed.queryParameters['start'], '90');
    expect(VideoLink.parse(yt.watch.toString())!.seconds, 90);
    final vimeo =
        VideoLink.parse('https://vimeo.com/123456789/abcdef1234#t=72s')!;
    expect(vimeo.embed.toString(),
        'https://player.vimeo.com/video/123456789?h=abcdef1234&dnt=1#t=72s');
    for (final bad in [
      'https://youtube.com.example/watch?v=dQw4w9WgXcQ',
      'https://other.com/video',
      'file:///tmp/a',
      'https://vimeo.com/abc'
    ]) {
      expect(VideoLink.parse(bad), isNull);
    }
  });

  late AppDatabase db;
  late String id;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final subject = await db.subjectDao
        .createSubject(name: 'Aulas', colorHex: '#123456', iconKey: 'book');
    id = await db.noteDao.createNote(subjectId: subject.id);
  });
  tearDown(() => db.close());

  test(
      'imagem offline e mídia duplicada preservam conteúdo, ordem e apresentação',
      () async {
    final dir = await Directory.systemTemp.createTemp('study-media-test');
    addTearDown(() => dir.delete(recursive: true));
    final images = NoteImages(db, directory: () async => dir);
    final bytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j1p8AAAAASUVORK5CYII=');
    final mediaId = await images.import(bytes, 'Aula.png');
    expect(await images.import(bytes, 'Outra.png'), mediaId);
    expect(await (await images.file(mediaId)).readAsBytes(), bytes);
    expect((await db.select(db.mediaAssetsTable).get()).length, 1);
    final video = Node(
        type: 'study_video',
        attributes: {'url': 'https://vimeo.com/123456789#t=72s'});
    final image = Node(type: 'study_image', attributes: {
      'mediaId': mediaId,
      'name': 'Aula.png',
      'width': 0.65,
      'align': 'right'
    });
    Future<void> save(List<Node> children) async {
      final doc =
          Document(root: Node(type: PageBlockKeys.type, children: children));
      final mapped = DocumentMapper.toBlockWriteModels(doc);
      await db.noteDao.saveNoteBlocks(
          noteId: id, blocks: mapped.blocks, previewText: mapped.previewText);
    }

    await save([paragraphNode(), image, video]);
    final copy = await db.noteDao.duplicateNote(id);
    await save([paragraphNode()]);
    final refs = await db.select(db.noteMediaRefsTable).get();
    expect(refs.single.noteId, copy);
    expect(refs.single.mediaId, mediaId);
    final rows = await db.noteDao.getBlocksForNote(copy);
    expect(rows.map((b) => b.type), ['paragraph', 'image', 'video']);
    final restored = DocumentMapper.fromBlockRows(rows).root.children;
    expect(restored[1].attributes, image.attributes);
    expect(restored[2].attributes, video.attributes);
    expect((await db.noteDao.watchNoteById(id).first)!.hasMedia, isFalse);
    expect((await db.noteDao.watchNoteById(copy).first)!.hasMedia, isTrue);
  });

  testWidgets('insere vídeo pelo menu do editor e salva sem abrir o player',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
            localizationsDelegates: [AppFlowyEditorLocalizations.delegate],
            home: Scaffold(body: NoteEditorPane(noteId: id)))));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('Inserir mídia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inserir vídeo'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextField)),
        'https://youtu.be/dQw4w9WgXcQ?t=90');
    await tester.tap(find.text('Inserir'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Reproduzir na nota'), findsOneWidget);
    final rows = await db.noteDao.getBlocksForNote(id);
    expect(rows.singleWhere((r) => r.type == 'video').plainText,
        contains('t=90s'));
    final editor =
        tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    expect(editor.document.root.children.map((n) => n.type),
        ['paragraph', 'study_video', 'paragraph']);
    await tester.tap(find.byTooltip('Opções do bloco'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mover para baixo'));
    await tester.pumpAndSettle();
    expect(editor.document.root.children.last.type, 'study_video');
    await tester.tap(find.byTooltip('Opções do bloco'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mover para cima'));
    await tester.pumpAndSettle();
    expect(editor.document.root.children[1].type, 'study_video');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
