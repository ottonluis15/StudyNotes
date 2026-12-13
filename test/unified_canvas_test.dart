import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/application/stroke_smoothing.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/export/export_note.dart';
import 'package:study_notes/features/editor/export/markdown_export.dart';
import 'package:study_notes/features/editor/export/pdf_export.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGOQd1gFRAwQCgAa3gQl/EwwKwAAAABJRU5ErkJggg==',
  );

  group('Modelos de papel, pincéis, suavização e QuickShape', () {
    test('NotePageConfig adapta contraste automaticamente entre folha clara e escura', () {
      const whitePaper = NotePageConfig(
        paper: DrawingPaperStyle.lined,
        backgroundColorArgb: 0xFFFFFFFF,
        lineSpacing: 32,
        showMarginLine: true,
      );
      expect(whitePaper.isDarkBackground(Colors.black), isFalse);
      expect(
        whitePaper.resolveForeground(Colors.black),
        const Color(0xFF1B202A),
      );

      const darkPaper = NotePageConfig(
        paper: DrawingPaperStyle.grid,
        backgroundColorArgb: 0xFF181C24,
      );
      expect(darkPaper.isDarkBackground(Colors.white), isTrue);
      expect(
        darkPaper.resolveForeground(Colors.white),
        const Color(0xFFF1F5F9),
      );

      final roundTrip = NotePageConfig.fromJson(whitePaper.toJson());
      expect(roundTrip, whitePaper);
    });

    test('StrokeStabilizer suaviza jitter e QuickShape reconhece linha e círculo', () {
      const stabilizer = StrokeStabilizer(StrokeStabilizerLevel.strong);
      const prev = InkPoint(Offset(10, 10), 0.5, 0.0, 0.0);
      const noisy = InkPoint(Offset(20, 30), 0.9, 0.2, 0.0);
      final smoothed = stabilizer.smooth(prev, noisy);
      expect(smoothed.position.dx, lessThan(20));
      expect(smoothed.position.dy, lessThan(30));

      // Linha reta com leve tremor
      final rawLine = [
        for (var i = 0; i <= 10; i++)
          InkPoint(Offset(20 + i * 20.0, 100 + (i.isEven ? 1.5 : -1.5)), 0.6, 0, 0),
      ];
      final snappedLine = QuickShapeRecognizer.recognize(rawLine);
      expect(snappedLine, isNotNull);
      expect(snappedLine!.first.position.dx, closeTo(20, 1));
      expect(snappedLine.last.position.dy, closeTo(snappedLine.first.position.dy, 2));

      // Círculo desenhado à mão
      final rawCircle = [
        for (var i = 0; i <= 32; i++)
          InkPoint(
            Offset(
              200 + 60 * math.cos(2 * math.pi * i / 32),
              200 + 60 * math.sin(2 * math.pi * i / 32),
            ),
            0.5,
            0,
            0,
          ),
      ];
      final snappedCircle = QuickShapeRecognizer.recognize(rawCircle);
      expect(snappedCircle, isNotNull);
      expect(snappedCircle!.length, greaterThan(20));
    });

    test('borracha de precisão divide traço no meio e preserva opacidade/pincéis', () {
      final stroke = InkStroke(
        'st-fountain',
        'fountain',
        0xFF2563EB,
        6,
        [
          for (var i = 0; i <= 20; i++)
            InkPoint(Offset(i * 10.0, 50), 0.7, 0.3, 0.4),
        ],
        opacity: 0.85,
      );
      final decoded = InkStroke.read(stroke.attributes);
      expect(decoded.tool, 'fountain');
      expect(decoded.opacity, closeTo(0.85, 0.001));

      // Apaga apenas o centro do traço em x=100
      final split = stroke.erasePointsNear(
        const Offset(100, 45),
        const Offset(100, 55),
        12,
      );
      expect(split.length, 2);
      expect(split.first.bounds.right, lessThan(100));
      expect(split.last.bounds.left, greaterThan(100));
    });
  });

  group('Persistência unificada, busca FTS5 e exportação PDF/Markdown', () {
    late AppDatabase db;
    late Directory tempDir;
    late NoteImages images;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      tempDir = await Directory.systemTemp.createTemp('study-unified-');
      images = NoteImages(db, directory: () async => tempDir);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('salva papel pautado, imagem livre e tinta unificada, duplica e exporta', () async {
      final subj = await db.subjectDao.createSubject(
        name: 'Cálculo',
        colorHex: '#2563EB',
        iconKey: 'calculator',
      );
      final noteId = await db.noteDao.createNote(
        subjectId: subj.id,
        title: 'Integrais',
      );
      final mediaId = await images.import(pngBytes, 'curva.png');

      final canvas = NoteCanvasDocumentState(
        configBlockId: 'cfg-1',
        inkBlockId: 'ink-1',
        pageConfig: const NotePageConfig(
          paper: DrawingPaperStyle.lined,
          backgroundColorArgb: 0xFFFDFBF2,
          lineSpacing: 32,
          showMarginLine: true,
        ),
        floatingImages: [
          FloatingImageItem(
            id: 'img-free-1',
            mediaId: mediaId,
            name: 'curva.png',
            x: 140,
            y: 260,
            width: 300,
            height: 200,
            rotation: 0.15,
            zIndex: 2,
            caption: 'Área sob a parábola',
          ),
        ],
        pageStrokes: [
          InkStroke(
            'p1',
            'fountain',
            0xFF1D2535,
            5,
            const [
              InkPoint(Offset(60, 120), 0.7, 0.3, 0.5),
              InkPoint(Offset(260, 180), 0.9, 0.4, 0.5),
            ],
            opacity: 0.9,
          ),
          InkStroke(
            'm1',
            'marker',
            0xFFFFC400,
            16,
            const [
              InkPoint(Offset(80, 100), 0.5, 0.1, 0),
              InkPoint(Offset(280, 100), 0.5, 0.1, 0),
            ],
            opacity: 0.36,
          ),
        ],
      );

      final doc = Document(
        root: Node(
          type: PageBlockKeys.type,
          children: [paragraphNode(text: 'Teorema Fundamental do Cálculo.')],
        ),
      );
      final mapped = DocumentMapper.toBlockWriteModels(doc, canvas: canvas);
      await db.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: mapped.blocks,
        previewText: mapped.previewText,
      );

      final rows = await db.noteDao.getBlocksForNote(noteId);
      final restoredCanvas = DocumentMapper.extractCanvasState(rows);
      expect(restoredCanvas.pageConfig.paper, DrawingPaperStyle.lined);
      expect(restoredCanvas.pageConfig.backgroundColorArgb, 0xFFFDFBF2);
      expect(restoredCanvas.floatingImages.single.x, 140);
      expect(restoredCanvas.floatingImages.single.caption, 'Área sob a parábola');
      expect(restoredCanvas.pageStrokes.length, 2);
      expect(restoredCanvas.pageStrokes.first.tool, 'fountain');
      expect(restoredCanvas.pageStrokes.first.opacity, closeTo(0.9, 0.01));

      final noteEntity = (await db.noteDao.watchNoteById(noteId).first)!;
      expect(noteEntity.hasDrawings, isTrue);
      expect(noteEntity.hasMedia, isTrue);

      // FTS5 indexa legenda da imagem livre!
      final hits = await db.tagAndSearchDao.searchNotes(query: 'parabola');
      expect(hits.map((h) => h.noteId), contains(noteId));

      // Duplicação preserva papel, imagem livre e traços independentes
      final copyId = await db.noteDao.duplicateNote(noteId);
      final copyCanvas =
          DocumentMapper.extractCanvasState(await db.noteDao.getBlocksForNote(copyId));
      expect(copyCanvas.pageConfig.paper, DrawingPaperStyle.lined);
      expect(copyCanvas.floatingImages.single.mediaId, mediaId);
      expect(copyCanvas.pageStrokes.length, 2);

      // Exportação PDF e Markdown incluem imagem livre e folha de tinta
      final snapshot = await ExportNote.load(db, images, noteId);
      final mdZip = exportMarkdown(snapshot);
      expect(mdZip.name, 'Integrais.zip');
      final archive = ZipDecoder().decodeBytes(mdZip.bytes);
      expect(archive.files.where((f) => f.name.startsWith('media/')).length, 2);

      final pdf = await exportPdf(snapshot);
      final rawPdf = latin1.decode(pdf.bytes);
      expect(rawPdf, startsWith('%PDF-'));
      expect(rawPdf, contains('/Subtype/Image'));
    });

    testWidgets('Editor unificado no viewport mobile permite trocar papel e desenhar sobre a folha', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final subj = await db.subjectDao.createSubject(
        name: 'Biologia',
        colorHex: '#059669',
        iconKey: 'dna',
      );
      final noteId = await db.noteDao.createNote(
        subjectId: subj.id,
        title: 'Mitose',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            localizationsDelegates: const [
              AppFlowyEditorLocalizations.delegate,
            ],
            home: Scaffold(body: NoteEditorPane(noteId: noteId)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Abre o seletor de Papel e cor de fundo e ativa Pautado
      await tester.tap(find.byTooltip('Papel e cor de fundo').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pautado'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Papel e cor de fundo da folha')))
          .pop();
      await tester.pumpAndSettle();

      // Alterna para o modo Desenhar sobre a folha e desenha com stylus
      await tester.tap(find.byTooltip('Modo Desenhar sobre a folha'));
      await tester.pumpAndSettle();
      final inkSurface = find.byKey(const ValueKey('unified-page-ink-input'));
      expect(inkSurface, findsOneWidget);

      final center = tester.getCenter(inkSurface);
      final pen = await tester.startGesture(
        center,
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(60, 20));
      await pen.up();
      await tester.pump(const Duration(seconds: 1));

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));

      final rows = await db.noteDao.getBlocksForNote(noteId);
      final saved = DocumentMapper.extractCanvasState(rows);
      expect(saved.pageConfig.paper, DrawingPaperStyle.lined);
      expect(saved.pageStrokes.length, 1);
    });
  });
}
