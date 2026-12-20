import 'dart:convert';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/application/pen_input.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/presentation/blocks/drawing_block.dart';
import 'package:study_notes/features/editor/presentation/drawing/drawing_pad.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Modelo vetorial de traços e persistência SQLite (Etapa 3)', () {
    test('codifica 20 bytes/ponto little-endian, suporta transformações e snap de régua', () {
      final stroke = InkStroke('s1', 'pen', 0xff1d2535, 5, const [
        InkPoint(Offset(10, 20), 0.25, 0.3, 0.5),
        InkPoint(Offset(80, 60), 0.85, 0.7, 1.1),
      ]);
      expect(stroke.bytes.length, 40);

      final recolored = stroke.recolored(0xffd53939);
      expect(recolored.id, isNot(stroke.id));
      expect(recolored.argb, 0xffd53939);

      final resized = stroke.resized(12);
      expect(resized.id, isNot(stroke.id));
      expect(resized.width, 12);

      final dup = stroke.duplicated(offset: const Offset(20, 15));
      expect(dup.id, isNot(stroke.id));
      expect(dup.points.first.position, const Offset(30, 35));

      // Régua ajusta ângulo próximo de 0° para linha perfeitamente horizontal.
      final snappedH = InkStroke.snapRulerEnd(
        const Offset(100, 100),
        const Offset(250, 103),
      );
      expect(snappedH.dy, closeTo(100, 0.01));

      // Com forceSnap (Shift), ajusta para múltiplo de 45°.
      final snapped45 = InkStroke.snapRulerEnd(
        const Offset(100, 100),
        const Offset(200, 185),
        forceSnap: true,
      );
      expect(
        (snapped45.dx - 100),
        closeTo(snapped45.dy - 100, 0.01),
      );
    });

    test('combina texto, imagem, vídeo e desenho na mesma nota e persiste em drawing_strokes', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final dir = await Directory.systemTemp.createTemp('study-stage3-mix');
      addTearDown(() async {
        await db.close();
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      final images = NoteImages(db, directory: () async => dir);
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j1p8AAAAASUVORK5CYII=',
      );
      final mediaId = await images.import(png, 'esquema.png');

      final subj = await db.subjectDao.createSubject(
        name: 'Geometria',
        colorHex: '#2563EB',
        iconKey: 'compass',
      );
      final noteId = await db.noteDao.createNote(
        subjectId: subj.id,
        title: 'Triângulos',
      );

      final penStroke = InkStroke('st-pen', 'pen', 0xff2563eb, 5, const [
        InkPoint(Offset(50, 50), 0.3, 0.2, 0.1),
        InkPoint(Offset(200, 120), 0.8, 0.5, 0.4),
      ]);
      final markerStroke = InkStroke('st-mk', 'marker', 0xffffc400, 9, const [
        InkPoint(Offset(60, 200), 0.6, 0.1, 0.0),
        InkPoint(Offset(320, 200), 0.6, 0.1, 0.0),
      ]);

      final doc = Document(
        root: Node(
          type: PageBlockKeys.type,
          children: [
            paragraphNode(text: 'Teorema de Pitágoras'),
            Node(
              type: 'study_image',
              attributes: {'mediaId': mediaId, 'name': 'esquema.png'},
            ),
            Node(
              type: 'study_video',
              attributes: {'url': 'https://youtu.be/dQw4w9WgXcQ?t=30s'},
            ),
            Node(
              type: drawingNodeType,
              attributes: {
                'paper': DrawingPaperStyle.grid.key,
                'inkRevision': 'rev-1',
                'ink': [penStroke.attributes, markerStroke.attributes],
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

      final note = (await db.noteDao.watchNoteById(noteId).first)!;
      expect(note.hasMedia, isTrue);
      expect(note.hasDrawings, isTrue);

      // Verifica diretamente a tabela drawing_strokes (BLOB 20 bytes/ponto + bbox + opacidade).
      final strokeRows = await db.select(db.drawingStrokesTable).get();
      expect(strokeRows.length, 2);
      strokeRows.sort((a, b) => a.zIndex.compareTo(b.zIndex));
      expect(strokeRows[0].toolType, 'pen');
      expect(strokeRows[0].opacity, 1.0);
      expect(strokeRows[0].pointCount, 2);
      expect(strokeRows[0].pointsBlob.length, 40);
      expect(strokeRows[0].minX, lessThan(strokeRows[0].maxX));

      expect(strokeRows[1].toolType, 'marker');
      expect(strokeRows[1].opacity, closeTo(0.34, 0.001));
      expect(strokeRows[1].pointCount, 2);
      expect(strokeRows[1].pointsBlob.length, 40);

      // Reconstrução fiel do documento com todos os tipos combinados e papel quadriculado.
      final restored = DocumentMapper.fromBlockRows(
        await db.noteDao.getBlocksForNote(noteId),
      );
      expect(
        restored.root.children.map((n) => n.type),
        [
          ParagraphBlockKeys.type,
          'study_image',
          'study_video',
          drawingNodeType,
        ],
      );
      expect(
        restored.root.children.last.attributes['paper'],
        DrawingPaperStyle.grid.key,
      );
    });
  });

  group('Rejeição de palma, ferramentas da lousa e canvas inline (Etapa 3)', () {
    test('PenInput.isLikelyPalm distingue toque de dedo de palma apoiada', () {
      const fingerTouch = PointerDownEvent(
        kind: PointerDeviceKind.touch,
        radiusMajor: 8,
        size: 0.04,
      );
      const widePalm = PointerDownEvent(
        kind: PointerDeviceKind.touch,
        radiusMajor: 28,
        size: 0.05,
      );
      const largePalm = PointerDownEvent(
        kind: PointerDeviceKind.touch,
        radiusMajor: 10,
        size: 0.25,
      );
      const stylus = PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        radiusMajor: 30,
      );
      expect(PenInput.isLikelyPalm(fingerTouch), isFalse);
      expect(PenInput.isLikelyPalm(widePalm), isTrue);
      expect(PenInput.isLikelyPalm(largePalm), isTrue);
      expect(PenInput.isLikelyPalm(stylus), isFalse);
    });

    testWidgets('rejeita palma por área e por hover da caneta, e suporta duplicar/recolorir/limpar', (tester) async {
      tester.view.physicalSize = const Size(1500, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      List<InkStroke> strokes = [];
      DrawingPaperStyle? selectedPaper;

      await tester.pumpWidget(
        MaterialApp(
          home: DrawingPad(
            initial: const [],
            onChanged: (next) => strokes = next,
            onPaperChanged: (p) => selectedPaper = p,
          ),
        ),
      );

      final surface = find.byKey(const ValueKey('drawing-input'));
      final area = tester.getRect(surface);
      final a = area.topLeft + const Offset(50, 50);
      final b = a + const Offset(90, 20);

      // Mesmo com o modo dedo ativado, palma larga e toque logo após hover de caneta são bloqueados.
      await tester.tap(find.text('Desenhar com o dedo'));
      await tester.pump();

      await tester.sendEventToBinding(
        PointerDownEvent(
          pointer: 10,
          kind: PointerDeviceKind.touch,
          position: a,
          radiusMajor: 30,
          timeStamp: const Duration(seconds: 1),
        ),
      );
      await tester.sendEventToBinding(
        PointerUpEvent(
          pointer: 10,
          kind: PointerDeviceKind.touch,
          position: a,
          timeStamp: const Duration(seconds: 1),
        ),
      );
      expect(strokes, isEmpty);

      // Hover da caneta arma a janela de rejeição de palma (500ms).
      await tester.sendEventToBinding(
        PointerHoverEvent(
          kind: PointerDeviceKind.stylus,
          position: a,
          timeStamp: const Duration(seconds: 2),
        ),
      );
      await tester.sendEventToBinding(
        PointerDownEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: a,
          timeStamp: const Duration(milliseconds: 2200),
        ),
      );
      await tester.sendEventToBinding(
        PointerUpEvent(
          pointer: 11,
          kind: PointerDeviceKind.touch,
          position: a,
          timeStamp: const Duration(milliseconds: 2220),
        ),
      );
      expect(strokes, isEmpty);

      // Traço com caneta stylus grava pressão e inclinação.
      await tester.sendEventToBinding(
        PointerDownEvent(
          pointer: 12,
          kind: PointerDeviceKind.stylus,
          position: a,
          pressureMin: 0,
          pressureMax: 1,
          pressure: 0.3,
          tilt: 0.5,
          timeStamp: const Duration(seconds: 3),
        ),
      );
      await tester.sendEventToBinding(
        PointerMoveEvent(
          pointer: 12,
          kind: PointerDeviceKind.stylus,
          position: b,
          delta: b - a,
          pressureMin: 0,
          pressureMax: 1,
          pressure: 0.85,
          tilt: 0.5,
          timeStamp: const Duration(milliseconds: 3020),
        ),
      );
      await tester.sendEventToBinding(
        PointerUpEvent(
          pointer: 12,
          kind: PointerDeviceKind.stylus,
          position: b,
          timeStamp: const Duration(milliseconds: 3040),
        ),
      );
      await tester.pump();
      expect(strokes.length, 1);

      // Selecionar, recolorir e duplicar o traço.
      await tester.tap(find.byTooltip('Selecionar e mover (S)'));
      await tester.pumpAndSettle();
      final tapSelect =
          await tester.startGesture(a, kind: PointerDeviceKind.mouse);
      await tapSelect.up();
      await tester.pump();

      await tester.tap(find.byTooltip('Vermelho'));
      await tester.pumpAndSettle();
      expect(strokes.single.argb, 0xffd53939);

      await tester.tap(find.byTooltip('Duplicar traços selecionados'));
      await tester.pump();
      expect(strokes.length, 2);

      // Trocar fundo do papel.
      await tester.tap(find.byTooltip('Papel e cor de fundo').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quadriculado'));
      await tester.pumpAndSettle();
      expect(selectedPaper, DrawingPaperStyle.grid);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      // Limpar folha e desfazer restaura os 2 traços.
      await tester.tap(find.byTooltip('Limpar folha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Limpar'));
      await tester.pumpAndSettle();
      expect(strokes, isEmpty);

      await tester.tap(find.byTooltip('Desfazer traço (Ctrl+Z)'));
      await tester.pump();
      expect(strokes.length, 2);

      // Ponta invertida da caneta apaga diretamente sem trocar ferramenta.
      await tester.sendEventToBinding(
        PointerDownEvent(
          pointer: 13,
          kind: PointerDeviceKind.invertedStylus,
          position: a,
          timeStamp: const Duration(seconds: 4),
        ),
      );
      await tester.sendEventToBinding(
        PointerUpEvent(
          pointer: 13,
          kind: PointerDeviceKind.invertedStylus,
          position: a,
          timeStamp: const Duration(milliseconds: 4020),
        ),
      );
      await tester.pump();
      expect(strokes.length, 1);
    });

    testWidgets('canvas inline na nota permite escrita direta com caneta sem abrir diálogo', (tester) async {
      final drawingNode = Node(type: drawingNodeType);
      final editor = EditorState(
        document: Document(
          root: Node(
            type: PageBlockKeys.type,
            children: [paragraphNode(text: 'Anotações'), drawingNode],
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
                child: DrawingBlockBuilder(editor).build(
                  BlockComponentContext(ctx, editor.document.root.children[1]),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final inline = find.byKey(const ValueKey('inline-drawing-canvas'));
      final center = tester.getCenter(inline);

      // Escrita direta com stylus no bloco inline grava o traço sem abrir o diálogo fullscreen.
      final pen = await tester.startGesture(
        center - const Offset(30, 0),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(60, 20));
      await pen.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('drawing-input')), findsNothing);
      final savedInk =
          editor.document.root.children[1].attributes['ink'] as List?;
      expect(savedInk, isNotNull);
      expect(savedInk!.length, 1);
      expect(find.text('Editar'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}
