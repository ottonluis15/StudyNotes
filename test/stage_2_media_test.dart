import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/application/video_link.dart';
import 'package:study_notes/features/editor/presentation/blocks/media_block.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j1p8AAAAASUVORK5CYII=',
  );

  group('VideoLink e marcações de timestamp (Etapa 2)', () {
    test('parseTimestamp e formatTimestamp suportam mm:ss, h:mm:ss e formatos curtos', () {
      expect(VideoLink.parseTimestamp('90'), 90);
      expect(VideoLink.parseTimestamp('1m30s'), 90);
      expect(VideoLink.parseTimestamp('01:30'), 90);
      expect(VideoLink.parseTimestamp('1:05:30'), 3930);
      expect(VideoLink.parseTimestamp('1h5m30s'), 3930);
      expect(VideoLink.parseTimestamp(''), isNull);
      expect(VideoLink.parseTimestamp('01:75'), isNull);
      expect(VideoLink.parseTimestamp('invalido'), isNull);

      expect(VideoLink.formatTimestamp(0), '00:00');
      expect(VideoLink.formatTimestamp(90), '01:30');
      expect(VideoLink.formatTimestamp(3930), '1:05:30');
    });

    test('embedAt e watchAt geram URLs seguras para YouTube e Vimeo com timestamp', () {
      final yt = VideoLink.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ')!;
      final ytEmbed = yt.embedAt(135, autoplay: true);
      expect(ytEmbed.host, 'www.youtube-nocookie.com');
      expect(ytEmbed.queryParameters['start'], '135');
      expect(ytEmbed.queryParameters['autoplay'], '1');
      expect(yt.watchAt(135).queryParameters['t'], '135s');

      final vimeo =
          VideoLink.parse('https://vimeo.com/123456789/abc123def')!;
      final vimeoEmbed = vimeo.embedAt(72, autoplay: true);
      expect(
        vimeoEmbed.toString(),
        'https://player.vimeo.com/video/123456789?h=abc123def&dnt=1&autoplay=1#t=72s',
      );
    });

    test('VideoBookmark ordena cronologicamente e serializa/desserializa', () {
      final json = VideoBookmark.listToJson(const [
        VideoBookmark(seconds: 180, label: 'Resumo final'),
        VideoBookmark(seconds: 45, label: 'Definição'),
      ]);
      final restored = VideoBookmark.listFromJson(json);
      expect(restored.map((b) => b.seconds), [45, 180]);
      expect(restored.first.formattedTime, '00:45');
      expect(restored.last.label, 'Resumo final');
    });
  });

  group('Armazenamento local e referências de mídia no banco (Etapa 2)', () {
    late AppDatabase db;
    late Directory tempDir;
    late NoteImages images;
    late String noteId;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      tempDir = await Directory.systemTemp.createTemp('study-stage2-media');
      images = NoteImages(db, directory: () async => tempDir);
      final subject = await db.subjectDao.createSubject(
        name: 'Física',
        colorHex: '#2563EB',
        iconKey: 'atom',
      );
      noteId = await db.noteDao.createNote(
        subjectId: subject.id,
        title: 'Ondulatória',
      );
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('salva localmente, vincula em note_media_refs, indexa legenda e limpa órfãos com segurança', () async {
      final mediaId = await images.import(pngBytes, 'onda.png');
      final meta = await images.getAsset(mediaId);
      expect(meta, isNotNull);
      expect(meta!.mimeType, 'image/png');
      expect(meta.widthPx, 1);
      expect(meta.heightPx, 1);
      expect(meta.localRelPath, 'media/$mediaId');

      final doc = Document(
        root: Node(
          type: PageBlockKeys.type,
          children: [
            Node(
              type: 'study_image',
              attributes: {
                'mediaId': mediaId,
                'name': 'onda.png',
                'caption': 'Diagrama de interferência construtiva',
                'width': 0.7,
                'align': 'left',
              },
            ),
          ],
        ),
      );
      final mapped = DocumentMapper.toBlockWriteModels(doc);
      await db.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: mapped.blocks,
        previewText: mapped.previewText,
      );

      // Referência registrada em note_media_refs e legenda pesquisável via FTS5.
      final assets = await images.listAssetsForNote(noteId);
      expect(assets.map((a) => a.id), [mediaId]);

      final search = await db.tagAndSearchDao.searchNotes(
        query: 'interferencia',
      );
      expect(search.map((r) => r.noteId), [noteId]);

      // Duplicar nota mantém a mídia compartilhada mesmo após removê-la da original.
      final copyId = await db.noteDao.duplicateNote(noteId);
      await db.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: DocumentMapper.toBlockWriteModels(
          Document.blank(withInitialText: true),
        ).blocks,
        previewText: '',
      );
      expect(await images.purgeUnreferencedFiles(), 0);
      expect(await (await images.file(mediaId)).exists(), isTrue);

      // Após exclusão definitiva da cópia, mídia órfã é removida do banco e do disco.
      await db.noteDao.permanentlyDeleteNote(copyId);
      expect(await images.purgeUnreferencedFiles(), 1);
      expect(await (await images.file(mediaId)).exists(), isFalse);
      expect(await images.getAsset(mediaId), isNull);
    });
  });

  group('Widgets de mídia no editor (Etapa 2)', () {
    late AppDatabase db;
    late Directory tempDir;
    late NoteImages images;
    late String noteId;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      tempDir = await Directory.systemTemp.createTemp('study-stage2-ui');
      images = NoteImages(db, directory: () async => tempDir);
      final subject = await db.subjectDao.createSubject(
        name: 'Cálculo',
        colorHex: '#4F46E5',
        iconKey: 'calculator',
      );
      noteId = await db.noteDao.createNote(
        subjectId: subject.id,
        title: 'Derivadas',
      );
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('imagem redimensiona por alça, alinha, edita legenda e reposiciona', (tester) async {
      final mediaId = (await tester.runAsync(
        () => images.import(pngBytes, 'grafico.png'),
      ))!;
      final imageNode = Node(
        type: 'study_image',
        attributes: {
          'mediaId': mediaId,
          'name': 'grafico.png',
          'width': 0.8,
          'align': 'center',
        },
      );
      final editor = EditorState(
        document: Document(
          root: Node(
            type: PageBlockKeys.type,
            children: [paragraphNode(text: 'Introdução'), imageNode],
          ),
        ),
      );
      addTearDown(editor.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StreamBuilder(
              stream: editor.transactionStream,
              builder: (ctx, _) => SingleChildScrollView(
                child: MediaBlockBuilder(editor, images).build(
                  BlockComponentContext(
                    ctx,
                    editor.document.root.children
                        .firstWhere((n) => n.type == 'study_image'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      // Alinhar à direita pelo botão inline.
      await tester.tap(find.byTooltip('Alinhar à direita'));
      await tester.pumpAndSettle();
      expect(editor.getNodeAtPath([1])!.attributes['align'], 'right');

      // Redimensionar pela alça lateral (em alinhamento à direita, arrastar para a direita reduz).
      await tester.drag(
        find.byKey(const ValueKey('image-resize-handle')),
        const Offset(120, 0),
      );
      await tester.pumpAndSettle();
      final newWidth =
          (editor.getNodeAtPath([1])!.attributes['width'] as num).toDouble();
      expect(newWidth, lessThan(0.8));

      // Editar legenda pelo menu do bloco.
      await tester.tap(find.byTooltip('Opções do bloco'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Editar legenda'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Gráfico da tangente');
      await tester.tap(find.text('Salvar'));
      await tester.pumpAndSettle();
      expect(
        editor.getNodeAtPath([1])!.attributes['caption'],
        'Gráfico da tangente',
      );

      // Reposicionar bloco de imagem para cima.
      await tester.tap(find.byTooltip('Opções do bloco'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mover para cima'));
      await tester.pumpAndSettle();
      expect(editor.document.root.children.first.type, 'study_image');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('vídeo adiciona, ordena, indexa no FTS5 e remove marcações de timestamp', (tester) async {
      final videoNode = Node(
        type: 'study_video',
        attributes: {'url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'},
      );
      final editor = EditorState(
        document: Document(
          root: Node(
            type: PageBlockKeys.type,
            children: [videoNode],
          ),
        ),
      );
      addTearDown(editor.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StreamBuilder(
              stream: editor.transactionStream,
              builder: (ctx, _) => SingleChildScrollView(
                child: MediaBlockBuilder(editor, images).build(
                  BlockComponentContext(ctx, editor.document.root.children.first),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> addMark(String time, String label) async {
        await tester.tap(find.text('Marcar timestamp'));
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), time);
        await tester.enterText(fields.at(1), label);
        await tester.tap(find.text('Salvar'));
        await tester.pumpAndSettle();
      }

      await addMark('02:15', 'Regra da cadeia');
      await addMark('00:45', 'Conceito inicial');

      final marks = VideoBookmark.listFromJson(
        editor.document.root.children.first.attributes['bookmarks'],
      );
      expect(marks.map((m) => m.seconds), [45, 135]);
      expect(find.text('00:45 · Conceito inicial'), findsOneWidget);
      expect(find.text('02:15 · Regra da cadeia'), findsOneWidget);

      // Persistir no SQLite e validar busca FTS5 pela anotação de timestamp.
      final mapped = DocumentMapper.toBlockWriteModels(editor.document);
      await db.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: mapped.blocks,
        previewText: mapped.previewText,
      );
      final found = await db.tagAndSearchDao.searchNotes(query: 'cadeia');
      expect(found.map((r) => r.noteId), [noteId]);

      // Remover primeiro marcador tocando no ícone de exclusão do chip.
      final chipIcons = find.descendant(
        of: find.byType(InputChip).first,
        matching: find.byType(Icon),
      );
      await tester.tap(chipIcons.last);
      await tester.pumpAndSettle();
      final remaining = VideoBookmark.listFromJson(
        editor.document.root.children.first.attributes['bookmarks'],
      );
      expect(remaining.length, 1);
      expect(remaining.single.seconds, 135);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}
