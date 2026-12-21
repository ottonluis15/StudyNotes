import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/application/video_link.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/export/export_note.dart';
import 'package:study_notes/features/editor/export/markdown_export.dart';
import 'package:study_notes/features/editor/export/pdf_export.dart';
import 'package:study_notes/features/editor/presentation/blocks/media_block.dart';
import 'package:study_notes/features/editor/presentation/blocks/note_video_player.dart';
import 'package:study_notes/features/editor/presentation/canvas/paper_background_painter.dart';
import 'package:study_notes/features/notes/presentation/notes_providers.dart';
import 'package:study_notes/features/notes/presentation/subject_notes_hub.dart';
import 'package:study_notes/features/settings/application/local_backup.dart';
import 'package:study_notes/features/subjects/domain/subject_entity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('v1.7.0 — Inserir vídeo: links e alinhamento na pauta', () {
    test('VideoLink aceita Shorts, youtu.be com ?si=, Vimeo e expõe thumbnail', () {
      final yt = VideoLink.parse('https://youtu.be/dQw4w9WgXcQ?si=abc123&t=42');
      expect(yt, isNotNull);
      expect(yt!.provider, 'YouTube');
      expect(yt.seconds, 42);
      expect(yt.thumbnailUri?.toString(), contains('dQw4w9WgXcQ'));

      final shorts = VideoLink.parse('https://www.youtube.com/shorts/dQw4w9WgXcQ');
      expect(shorts, isNotNull);
      expect(shorts!.provider, 'YouTube');

      final vimeo = VideoLink.parse('https://vimeo.com/123456789/abcdef');
      expect(vimeo, isNotNull);
      expect(vimeo!.provider, 'Vimeo');
      expect(vimeo.privateHash, 'abcdef');
    });

    test('NoteVideoPlayer serve iframe virtual HTTPS com origin e Referrer-Policy válidos', () {
      final yt = VideoLink.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=90')!;
      final ytUri = NoteVideoPlayer.buildIframeUri(yt, autoplay: true);
      expect(ytUri.host, 'www.youtube.com');
      expect(ytUri.path, '/embed/dQw4w9WgXcQ');
      expect(ytUri.queryParameters['origin'], NoteVideoPlayer.appOrigin);
      expect(
        ytUri.queryParameters['widget_referrer'],
        NoteVideoPlayer.appReferer,
      );
      expect(ytUri.queryParameters['enablejsapi'], '1');
      expect(ytUri.queryParameters['start'], '90');
      expect(ytUri.queryParameters['autoplay'], '1');

      final vimeo = VideoLink.parse('https://vimeo.com/123456789/abcdef#t=42s')!;
      final vimeoUri = NoteVideoPlayer.buildIframeUri(vimeo);
      expect(vimeoUri.host, 'player.vimeo.com');
      expect(vimeoUri.fragment, 't=42s');

      final html = NoteVideoPlayer.buildEmbedHtml(yt, autoplay: true);
      expect(
        html,
        contains('<meta name="referrer" content="strict-origin-when-cross-origin">'),
      );
      expect(html, contains('referrerpolicy="strict-origin-when-cross-origin"'));
      expect(html, isNot(contains('loading="lazy"')));

      final resp = NoteVideoPlayer.buildVirtualPageResponse(yt, autoplay: true);
      expect(resp.statusCode, 200);
      expect(resp.contentType, 'text/html');
      expect(
        resp.headers?['Referrer-Policy'],
        'strict-origin-when-cross-origin',
      );
      expect(utf8.decode(resp.data!), html);
    });

    late AppDatabase db;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets(
      'Bloco de vídeo no papel pautado trava altura em múltiplo exato de lineSpacing',
      (tester) async {
        tester.view.physicalSize = const Size(900, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final doc = Document.blank()
          ..insert(
            [0],
            [
              paragraphNode(text: 'Antes do vídeo'),
              Node(
                type: 'study_video',
                attributes: const {
                  'url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
                },
              ),
              paragraphNode(text: 'Depois do vídeo'),
            ],
          );
        final editorState = EditorState(document: doc);
        addTearDown(editorState.dispose);

        final images = NoteImages(db, directory: () async => Directory.systemTemp);

        const step = 32.0;
        const config = NotePageConfig(
          paper: DrawingPaperStyle.lined,
          lineSpacing: step,
        );
        final lineMetrics = PaperLineMetrics.compute(
          config: config,
          requestedFontSize: 16,
          headerHeight: 0,
        );
        final zeroPadConfig = standardBlockComponentConfiguration.copyWith(
          padding: (_) => EdgeInsets.zero,
        );
        final mediaBuilder = MediaBlockBuilder(
          editorState,
          images,
          configuration: zeroPadConfig,
          lineSpacing: lineMetrics.step,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 720,
                height: 950,
                child: AppFlowyEditor(
                  editorState: editorState,
                  editorStyle: EditorStyle.desktop(
                    padding: EdgeInsets.zero,
                    textStyleConfiguration: TextStyleConfiguration(
                      text: TextStyle(
                        fontSize: lineMetrics.fontSize,
                        height: lineMetrics.lineHeightRatio,
                      ),
                      lineHeight: lineMetrics.lineHeightRatio,
                      applyHeightToFirstAscent: true,
                      applyHeightToLastDescent: true,
                      leadingDistribution: TextLeadingDistribution.even,
                    ),
                  ),
                  blockComponentBuilders: {
                    ...standardBlockComponentBuilderMap,
                    ParagraphBlockKeys.type: ParagraphBlockComponentBuilder(
                      configuration: zeroPadConfig,
                    ),
                    'study_video': mediaBuilder,
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final topBefore = tester
            .getTopLeft(find.text('Antes do vídeo', findRichText: true))
            .dy;
        final topAfter = tester
            .getTopLeft(find.text('Depois do vídeo', findRichText: true))
            .dy;
        final delta = topAfter - topBefore;
        expect(
          (delta / step).round() * step,
          closeTo(delta, 0.01),
          reason: 'Distância vertical ($delta) deve ser múltipla exata de $step',
        );
      },
    );
  });

  group('v1.7.0 — Pastas dentro da matéria (Drift v3 + Backup + UI)', () {
    test(
      'CRUD de pastas, mover notas, excluir mantendo/apagando e backup/restore',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final dir = await Directory.systemTemp.createTemp('study-v170-folders');
        addTearDown(() async {
          await db.close();
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        final subj = await db.subjectDao.createSubject(
          name: 'Cálculo',
          colorHex: '#2563EB',
          iconKey: 'calculator',
        );
        final folderA = await db.noteDao.createFolder(
          subjectId: subj.id,
          name: 'Derivadas',
          colorHex: '#059669',
        );
        final folderB = await db.noteDao.createFolder(
          subjectId: subj.id,
          name: 'Integrais',
        );

        final note1 = await db.noteDao.createNote(
          subjectId: subj.id,
          folderId: folderA,
          title: 'Regra da cadeia',
        );
        final note2 = await db.noteDao.createNote(
          subjectId: subj.id,
          folderId: folderB,
          title: 'Substituição simples',
        );

        final folders = await db.noteDao.watchFolders(subj.id).first;
        expect(folders.length, 2);
        expect(
          folders.firstWhere((f) => f.id == folderA).noteCount,
          1,
        );

        // Backup e Restore em outro banco preservam pastas e folder_id
        final backupFile = File('${dir.path}/test.studybackup');
        final images = NoteImages(db, directory: () async => dir);
        await LocalBackup(db, images).create(backupFile);

        final db2 = AppDatabase(NativeDatabase.memory());
        addTearDown(db2.close);
        final images2 = NoteImages(db2, directory: () async => dir);
        await LocalBackup(db2, images2).restore(backupFile);
        final restoredFolders = await db2.noteDao.watchFolders(subj.id).first;
        expect(restoredFolders.length, 2);
        final restoredNote1 = await db2.noteDao.watchNoteById(note1).first;
        expect(restoredNote1?.folderId, folderA);
        expect(restoredNote1?.folderName, 'Derivadas');

        // Excluir folderA mantendo notas na matéria
        await db.noteDao.deleteFolder(folderA, deleteNotes: false);
        final afterKeep = await db.noteDao.watchNoteById(note1).first;
        expect(afterKeep, isNotNull);
        expect(afterKeep!.folderId, isNull);

        // Excluir folderB enviando notas para a lixeira
        await db.noteDao.deleteFolder(folderB, deleteNotes: true);
        final afterTrash = await db.noteDao.watchNoteById(note2).first;
        expect(afterTrash, isNull);
        final trashed = await db.noteDao.watchTrashedNotes().first;
        expect(trashed.any((n) => n.id == note2), isTrue);
      },
    );

  });

  group('v1.7.0 — Pastas dentro da matéria: UI mobile', () {
    late AppDatabase widgetDb;
    late SubjectEntity subjectEntity;

    setUp(() async {
      widgetDb = AppDatabase(NativeDatabase.memory());
      final subj = await widgetDb.subjectDao.createSubject(
        name: 'Física',
        colorHex: '#2563EB',
        iconKey: 'atom',
      );
      await widgetDb.noteDao
          .createNote(subjectId: subj.id, title: 'Cinemática');
      subjectEntity = (await widgetDb.subjectDao.watchSubjects().first).single;
    });

    tearDown(() async {
      await widgetDb.close();
    });

    testWidgets(
      'Mobile (360×740): SubjectNotesHub cria pasta e navega com breadcrumb sem overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(widgetDb),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    final notesAsync =
                        ref.watch(notesBySubjectProvider(subjectEntity.id));
                    return SubjectNotesHub(
                      subject: subjectEntity,
                      notesAsync: notesAsync,
                      onRetry: () {},
                      onOpenNote: (_) {},
                      onCreateNote: () {},
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        // Cria nova pasta
        await tester.tap(find.byTooltip('Nova pasta'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.enterText(
          find.byKey(const ValueKey('folder-name-input')),
          'Provas',
        );
        await tester.tap(find.byKey(const ValueKey('folder-save-btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Provas'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Entra na pasta e verifica breadcrumb
        await tester.tap(find.text('Provas'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.textContaining('Provas (0)'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });

  group('v1.7.0 — Exportação por folha (PDF visual/limpo e Markdown)', () {
    test(
      'ExportNote separa folhas, preserva Folha 2 rica e exporta PDF visual, limpo e Markdown',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final dir = await Directory.systemTemp.createTemp('study-v170-export');
        addTearDown(() async {
          await db.close();
          if (await dir.exists()) await dir.delete(recursive: true);
        });
        final images = NoteImages(db, directory: () async => dir);
        final subj = await db.subjectDao.createSubject(
          name: 'Álgebra',
          colorHex: '#4F46E5',
          iconKey: 'calculator',
        );
        final noteId = await db.noteDao.createNote(
          subjectId: subj.id,
          title: 'Vetores e Matrizes',
        );

        final page1Doc = Document.blank()
          ..insert(
            [0],
            [paragraphNode(text: 'Conteúdo da folha 1')],
          );
        final page2Doc = Document.blank()
          ..insert(
            [0],
            [
              headingNode(level: 2, text: 'Título na Folha 2'),
              paragraphNode(
                text: 'Texto em negrito',
                attributes: const {},
              ),
              Node(
                type: 'code',
                attributes: const {
                  'code': 'det(A) = ad - bc',
                  'language': 'texto',
                },
              ),
            ],
          );

        final stroke = InkStroke(
          'ink-p0',
          'pen',
          0xFF2563EB,
          4.0,
          const [
            InkPoint(Offset(100, 120), 0.6, 0, 0),
            InkPoint(Offset(300, 160), 0.6, 0, 0),
          ],
        );

        final canvas = NoteCanvasDocumentState(
          configBlockId: 'cfg-exp',
          inkBlockId: 'ink-exp',
          pageConfig: const NotePageConfig(paper: DrawingPaperStyle.lined),
          pageStrokes: [stroke],
          floatingDrawings: [
            FloatingDrawingItem(
              id: 'drw-exp',
              x: 120,
              y: 260,
              width: 320,
              height: 220,
              backgroundColorArgb: 0x80FEF9C3,
              hasShadow: true,
              hasBorder: true,
              borderColorArgb: 0xFF2563EB,
              borderWidth: 2.0,
              strokes: [stroke],
            ),
          ],
          extraPages: [
            NotePageSheet(
              id: 'sheet-2',
              inkBlockId: 'ink-sheet-2',
              pageConfig: const NotePageConfig(
                orientation: PageOrientation.landscape,
                paper: DrawingPaperStyle.grid,
              ),
              documentJson: page2Doc.toJson(),
            ),
          ],
        );

        final mapped = DocumentMapper.toBlockWriteModels(
          page1Doc,
          canvas: canvas,
        );
        await db.noteDao.saveNoteBlocks(
          noteId: noteId,
          blocks: mapped.blocks,
          previewText: mapped.previewText,
        );

        final exported = await ExportNote.load(db, images, noteId);
        expect(exported.sheets.length, 2);
        expect(exported.sheets[0].floatingDrawings.length, 1);
        expect(exported.sheets[0].pageInkOverlayAsset, isNotNull);
        expect(
          exported.sheets[1].blocks.any((b) => b.type == 'heading_2'),
          isTrue,
        );
        expect(
          exported.sheets[1].blocks.any((b) => b.type == 'code'),
          isTrue,
        );

        final pdfVisual =
            await exportPdf(exported, mode: PdfExportMode.visualSheet);
        expect(pdfVisual.bytes.length, greaterThan(500));

        final pdfClean =
            await exportPdf(exported, mode: PdfExportMode.cleanDocument);
        expect(pdfClean.bytes.length, greaterThan(500));

        final mdZip = exportMarkdown(exported);
        expect(mdZip.name.endsWith('.zip'), isTrue);
        final archive = ZipDecoder().decodeBytes(mdZip.bytes);
        final mdFile =
            archive.files.firstWhere((f) => f.name.endsWith('.md'));
        final mdText = utf8.decode(mdFile.content as List<int>);
        expect(mdText, contains('## Folha 2'));
        expect(mdText, contains('### Título na Folha 2'));
        expect(mdText, contains('det(A) = ad - bc'));
      },
    );
  });
}
