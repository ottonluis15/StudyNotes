import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/app.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/export/export_note.dart';
import 'package:study_notes/features/editor/export/markdown_export.dart';
import 'package:study_notes/features/editor/export/pdf_export.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';
import 'package:study_notes/features/notes/presentation/subject_notes_hub.dart';
import 'package:study_notes/features/subjects/domain/subject_cover.dart';
import 'package:study_notes/features/subjects/presentation/subjects_home_pane.dart';
import 'package:study_notes/features/tutorial/presentation/tutorial_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGOQd1gFRAwQCgAa3gQl/EwwKwAAAABJRU5ErkJggg==',
  );

  group('v1.2.0 — Múltiplas folhas, capas de matéria e FTS5/PDF/Markdown', () {
    late AppDatabase db;
    late Directory tempDir;
    late NoteImages images;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      tempDir = await Directory.systemTemp.createTemp('study-v120-');
      images = NoteImages(db, directory: () async => tempDir);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('salva múltiplas folhas com texto, imagem e traços independentes, busca FTS5 e exporta', () async {
      final subj = await db.subjectDao.createSubject(
        name: 'Física',
        colorHex: '#2563EB',
        iconKey: 'atom',
      );
      final noteId = await db.noteDao.createNote(
        subjectId: subj.id,
        title: 'Dinâmica',
      );
      final mediaId = await images.import(pngBytes, 'forca.png');

      final page2Doc = Document(
        root: Node(
          type: PageBlockKeys.type,
          children: [paragraphNode(text: 'Segunda Lei de Newton na folha extra.')],
        ),
      );
      final canvas = NoteCanvasDocumentState(
        configBlockId: 'cfg-p0',
        inkBlockId: 'ink-p0',
        pageConfig: const NotePageConfig(paper: DrawingPaperStyle.lined),
        extraPages: [
          NotePageSheet(
            id: 'sheet-p1',
            inkBlockId: 'ink-p1',
            pageConfig: const NotePageConfig(
              paper: DrawingPaperStyle.grid,
              backgroundColorArgb: 0xFFFDFBF2,
            ),
            floatingImages: [
              FloatingImageItem(
                id: 'img-p1',
                mediaId: mediaId,
                name: 'forca.png',
                x: 80,
                y: 140,
                width: 240,
                height: 160,
                caption: 'Diagrama vetorial',
              ),
            ],
            pageStrokes: [
              InkStroke(
                'st-p1',
                'pen',
                0xFF2563EB,
                4,
                const [
                  InkPoint(Offset(40, 80), 0.7, 0, 0),
                  InkPoint(Offset(180, 120), 0.7, 0, 0),
                ],
              ),
            ],
            documentJson: page2Doc.toJson(),
          ),
        ],
      );
      final page1Doc = Document(
        root: Node(
          type: PageBlockKeys.type,
          children: [paragraphNode(text: 'Primeira Lei da Inércia.')],
        ),
      );

      final mapped = DocumentMapper.toBlockWriteModels(page1Doc, canvas: canvas);
      await db.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: mapped.blocks,
        previewText: mapped.previewText,
      );

      final rows = await db.noteDao.getBlocksForNote(noteId);
      final restored = DocumentMapper.extractCanvasState(rows);
      expect(restored.totalPages, 2);
      expect(restored.extraPages.single.pageConfig.paper, DrawingPaperStyle.grid);
      expect(restored.extraPages.single.floatingImages.single.caption, 'Diagrama vetorial');
      expect(restored.extraPages.single.pageStrokes.length, 1);
      expect(
        DocumentMapper.extractPlainTextFromDocumentJson(
          restored.extraPages.single.documentJson,
        ),
        contains('Segunda Lei de Newton'),
      );

      // Busca FTS5 encontra texto escrito na Folha 2!
      final hits = await db.tagAndSearchDao.searchNotes(query: 'Newton');
      expect(hits.map((h) => h.noteId), contains(noteId));

      // Exportação Markdown e PDF incluem Folha 2
      final snapshot = await ExportNote.load(db, images, noteId);
      final md = exportMarkdown(snapshot);
      expect(md.name, 'Dinâmica.zip');
      final pdf = await exportPdf(snapshot);
      expect(latin1.decode(pdf.bytes), startsWith('%PDF-'));
    });

    test('SubjectCoverStore retorna 1ª nota criada como capa padrão e persiste capas personalizadas', () async {
      final subj = await db.subjectDao.createSubject(
        name: 'Química',
        colorHex: '#059669',
        iconKey: 'flask',
      );
      final store = SubjectCoverStore(db);

      expect((await store.getCover(subj.id)).kind, SubjectCoverKind.auto);
      expect(await store.watchFirstCreatedNote(subj.id).first, isNull);

      final firstNoteId =
          await db.noteDao.createNote(subjectId: subj.id, title: 'Primeira Nota');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await db.noteDao.createNote(subjectId: subj.id, title: 'Segunda Nota');

      final firstRef = await store.watchFirstCreatedNote(subj.id).first;
      expect(firstRef?.noteId, firstNoteId);
      expect(firstRef?.title, 'Primeira Nota');

      // Capa personalizada por desenho
      final drawnCover = SubjectCover.drawing(
        backgroundColorArgb: 0xFF181C24,
        paper: DrawingPaperStyle.dotted,
        strokes: [
          InkStroke('c1', 'pen', 0xFFFFFFFF, 5, const [
            InkPoint(Offset(100, 100), 0.7, 0, 0),
            InkPoint(Offset(250, 220), 0.7, 0, 0),
          ]),
        ],
      );
      await store.saveCover(subj.id, drawnCover);
      final readDrawn = await store.getCover(subj.id);
      expect(readDrawn.kind, SubjectCoverKind.drawing);
      expect(readDrawn.backgroundColorArgb, 0xFF181C24);
      expect(readDrawn.strokes.length, 1);

      // Capa personalizada por imagem
      final mediaId = await images.import(pngBytes, 'capa.png');
      await store.saveCover(subj.id, SubjectCover.image(mediaId));
      final readImg = await store.getCover(subj.id);
      expect(readImg.kind, SubjectCoverKind.image);
      expect(readImg.mediaId, mediaId);

      // Restaurar capa padrão
      await store.saveCover(subj.id, const SubjectCover.auto());
      expect((await store.getCover(subj.id)).kind, SubjectCoverKind.auto);
    });

    testWidgets('Desktop: Página Inicial -> Central Visual -> Nova folha -> Tutorial -> Ctrl+;', (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final subj = await db.subjectDao.createSubject(
        name: 'Matemática',
        colorHex: '#2563EB',
        iconKey: 'calculator',
      );
      await db.noteDao.createNote(subjectId: subj.id, title: 'Derivadas');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const StudyNotesApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Abre na Página Inicial com todas as matérias
      expect(find.byType(SubjectsHomePane), findsOneWidget);
      expect(find.text('Matemática'), findsWidgets);

      // 2. Clica na matéria e abre a Central Visual com todas as notas
      await tester.tap(find.text('Matemática').last);
      await tester.pumpAndSettle();
      expect(find.byType(SubjectNotesHub), findsOneWidget);
      expect(find.text('Derivadas'), findsWidgets);
      expect(find.text('Selecionar'), findsOneWidget);
      expect(find.text('Foto'), findsOneWidget);

      // 3. Clica na nota, abre o editor e adiciona uma 2ª folha
      await tester.tap(find.text('Derivadas').last);
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditorPane), findsOneWidget);
      expect(find.text('Folha 1 / 1'), findsOneWidget);

      await tester.tap(find.text('Nova folha'));
      await tester.pumpAndSettle();
      expect(find.text('Folha 2 / 2'), findsOneWidget);

      // Vai para Folha 1 e volta para Folha 2 repetidamente sem erro de Node disposed!
      await tester.tap(find.byTooltip('Folha anterior (Alt+PageUp)'));
      await tester.pumpAndSettle();
      expect(find.text('Folha 1 / 2'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Próxima folha (Alt+PageDown)'));
      await tester.pumpAndSettle();
      expect(find.text('Folha 2 / 2'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Alterna para visualização "Uma embaixo da outra" (ambas visíveis na vertical)
      await tester.tap(find.byTooltip('Ver folhas: Uma embaixo da outra'));
      await tester.pumpAndSettle();
      final s0Vert = find.byKey(const ValueKey('sheet-page-0'));
      final s1Vert = find.byKey(const ValueKey('sheet-page-1'));
      expect(s0Vert, findsOneWidget);
      expect(s1Vert, findsOneWidget);
      expect(tester.getTopLeft(s1Vert).dy, greaterThan(tester.getTopLeft(s0Vert).dy));
      expect(tester.takeException(), isNull);

      // Alterna para visualização "Lado a lado" (ambas visíveis na horizontal)
      await tester.tap(find.byTooltip('Ver folhas: Lado a lado'));
      await tester.pumpAndSettle();
      final s0Side = find.byKey(const ValueKey('sheet-page-0'));
      final s1Side = find.byKey(const ValueKey('sheet-page-1'));
      expect(s0Side, findsOneWidget);
      expect(s1Side, findsOneWidget);
      expect(tester.getTopLeft(s1Side).dx, greaterThan(tester.getTopLeft(s0Side).dx));
      expect(tester.takeException(), isNull);

      // Volta para visualização "Individual"
      await tester.tap(find.byTooltip('Ver folhas: Individual'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sheet-page-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('sheet-page-0')), findsNothing);

      // 4. Abre a aba Tutorial na barra lateral
      await tester.tap(find.text('Tutorial'));
      await tester.pumpAndSettle();
      expect(find.byType(TutorialPane), findsOneWidget);
      expect(find.text('Como usar o Caderno de Estudos'), findsOneWidget);

      // 5. Atalho global Ctrl+; abre a janela com todos os atalhos
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.semicolon);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Todos os atalhos (Ctrl + ;)'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
