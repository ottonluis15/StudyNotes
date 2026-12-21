import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/presentation/canvas/floating_drawing_layer.dart';
import 'package:study_notes/features/editor/presentation/canvas/page_ink_layer.dart';
import 'package:study_notes/features/editor/presentation/drawing/drawing_pad.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v1.7.0 — DrawingPad: atalhos, botão direito, scroll e aparência', () {
    testWidgets(
      'Atalhos continuam funcionando após clicar na barra e após sair de caixa de texto inline',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: DrawingPad(
              initial: const [],
              onChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Troca ferramenta via botão e depois por atalho R (Régua)
        await tester.tap(find.byTooltip('Caneta tinteiro (T)'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pumpAndSettle();
        // Controles contextuais da régua devem aparecer!
        expect(find.text('15°'), findsOneWidget);
        expect(find.text('Fixo'), findsOneWidget);

        // Abre caixa de texto inline, conclui, e confirma que atalho P volta a funcionar
        await tester.tap(find.byTooltip('Adicionar caixa de texto'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Concluir edição'));
        await tester.pumpAndSettle();
        // Voltou para caneta (P) -> controles da régua somem
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.pumpAndSettle();
        expect(find.text('Fixo'), findsNothing);
      },
    );

    testWidgets(
      'Scroll move a lousa e Ctrl+scroll altera o zoom no DrawingPad',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: DrawingPad(
              initial: const [],
              onChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final center = tester.getCenter(find.byKey(const ValueKey('drawing-input')));
        final beforeZoom =
            tester.widget<Text>(find.byKey(const ValueKey('pad-zoom-label'))).data;
        expect(beforeZoom, '100%');

        // Scroll normal (move viewport)
        final scrollEvent = PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, 120),
        );
        tester.binding.handlePointerEvent(scrollEvent);
        await tester.pumpAndSettle();

        // Ctrl + scroll dá zoom in
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        final zoomInEvent = PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
        );
        tester.binding.handlePointerEvent(zoomInEvent);
        await tester.pumpAndSettle();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        final afterZoom =
            tester.widget<Text>(find.byKey(const ValueKey('pad-zoom-label'))).data;
        expect(afterZoom, isNot('100%'));
      },
    );

    testWidgets(
      'Arrastar com botão direito do mouse move a lousa sem desenhar traço',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var strokes = <InkStroke>[];

        await tester.pumpWidget(
          MaterialApp(
            home: DrawingPad(
              initial: const [],
              onChanged: (next) => strokes = next,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final beforeRect =
            tester.getRect(find.byKey(const ValueKey('drawing-input')));
        final gesture = await tester.startGesture(
          beforeRect.center,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.moveBy(const Offset(90, 60));
        await gesture.up();
        await tester.pumpAndSettle();

        final afterRect =
            tester.getRect(find.byKey(const ValueKey('drawing-input')));
        expect(afterRect.left - beforeRect.left, greaterThan(60));
        expect(afterRect.top - beforeRect.top, greaterThan(35));
        expect(strokes, isEmpty);
      },
    );

    test(
      'Transparência de fundo, sombra e contorno persistem no SQLite e respeitam contraste',
      () async {
        expect(
          DrawingPad.isEffectivelyDark(0x00000000, fallbackIsDark: false),
          isFalse,
        );
        expect(
          DrawingPad.isEffectivelyDark(0x00FFFFFF, fallbackIsDark: true),
          isTrue,
        );
        expect(
          DrawingPad.isEffectivelyDark(0xFF181C24, fallbackIsDark: false),
          isTrue,
        );

        final db = AppDatabase(NativeDatabase.memory());
        final dir = await Directory.systemTemp.createTemp('study-v170-style');
        addTearDown(() async {
          await db.close();
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        final subj = await db.subjectDao.createSubject(
          name: 'Artes',
          colorHex: '#7C3AED',
          iconKey: 'palette',
        );
        final noteId = await db.noteDao.createNote(
          subjectId: subj.id,
          title: 'Transparência',
        );

        const canvas = NoteCanvasDocumentState(
          configBlockId: 'cfg-1',
          inkBlockId: 'ink-1',
          floatingDrawings: [
            FloatingDrawingItem(
              id: 'drw-style',
              x: 40,
              y: 120,
              width: 300,
              height: 200,
              backgroundColorArgb: 0x66FEF9C3, // 40% creme
              hasShadow: true,
              hasBorder: true,
              borderColorArgb: 0xFF2563EB,
              borderWidth: 3.0,
            ),
          ],
        );

        final mapped = DocumentMapper.toBlockWriteModels(
          Document.blank(withInitialText: true),
          canvas: canvas,
        );
        await db.noteDao.saveNoteBlocks(
          noteId: noteId,
          blocks: mapped.blocks,
          previewText: mapped.previewText,
        );

        final restored = DocumentMapper.extractCanvasState(
          await db.noteDao.getBlocksForNote(noteId),
        );
        final item = restored.floatingDrawings.single;
        expect(item.backgroundColorArgb, 0x66FEF9C3);
        expect(item.hasShadow, isTrue);
        expect(item.hasBorder, isTrue);
        expect(item.borderColorArgb, 0xFF2563EB);
        expect(item.borderWidth, 3.0);
      },
    );
  });

  group('v1.7.0 — Barra superior do FloatingDrawingLayer', () {
    testWidgets(
      'Desktop: barra fica oculta por padrão e aparece ao passar o mouse',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const item = FloatingDrawingItem(
          id: 'hover-1',
          x: 120,
          y: 160,
          width: 300,
          height: 200,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  FloatingDrawingLayer(
                    items: const [item],
                    mode: CanvasEditorMode.text,
                    pageWidth: 860,
                    pageHeight: 1120,
                    selectedId: null,
                    isCompact: false,
                    onSelect: (_) {},
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final barFinder =
            find.byKey(const ValueKey('floating-drw-bar-opacity-hover-1'));
        expect(tester.widget<AnimatedOpacity>(barFinder).opacity, 0.0);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(250, 250));
        await tester.pumpAndSettle();
        expect(tester.widget<AnimatedOpacity>(barFinder).opacity, 1.0);

        await mouse.moveTo(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(tester.widget<AnimatedOpacity>(barFinder).opacity, 0.0);
      },
    );

    testWidgets(
      'Mobile: barra fica oculta no modo Texto e aparece apenas no modo Mover',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const item = FloatingDrawingItem(
          id: 'mob-1',
          x: 20,
          y: 120,
          width: 240,
          height: 160,
        );

        Widget build(CanvasEditorMode mode) => MaterialApp(
              home: Scaffold(
                body: Stack(
                  children: [
                    FloatingDrawingLayer(
                      items: const [item],
                      mode: mode,
                      pageWidth: 360,
                      pageHeight: 740,
                      selectedId: null,
                      isCompact: true,
                      onSelect: (_) {},
                      onChanged: (_) {},
                    ),
                  ],
                ),
              ),
            );

        final barFinder =
            find.byKey(const ValueKey('floating-drw-bar-opacity-mob-1'));

        await tester.pumpWidget(build(CanvasEditorMode.text));
        await tester.pumpAndSettle();
        expect(tester.widget<AnimatedOpacity>(barFinder).opacity, 0.0);

        await tester.pumpWidget(build(CanvasEditorMode.objects));
        await tester.pumpAndSettle();
        expect(tester.widget<AnimatedOpacity>(barFinder).opacity, 1.0);
      },
    );
  });

  group('v1.7.0 — Caneta: Redimensionar seleção (S) e Régua melhorada (R)', () {
    testWidgets(
      'Arrastar alça de canto redimensiona o traço selecionado e desfaz em 1 undo',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final stroke = InkStroke(
          's1',
          'pen',
          0xFF1D2535,
          4.0,
          const [
            InkPoint(Offset(100, 100), 0.5, 0, 0),
            InkPoint(Offset(200, 100), 0.5, 0, 0),
            InkPoint(Offset(200, 200), 0.5, 0, 0),
          ],
        );
        final ctrl = PageInkController(
          initialStrokes: [stroke],
          drawWithFinger: true,
        )
          ..setTool(PageInkTool.select)
          ..setSelectedIds({'s1'});
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1000,
                height: 720,
                child: PageInkLayer(
                  controller: ctrl,
                  mode: CanvasEditorMode.draw,
                  pageWidth: 1000,
                  pageHeight: 720,
                  isDarkBackground: false,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final origBounds = ctrl.strokes.single.bounds;
        // Alça inferior direita em selection.inflate(6).bottomRight
        final brHandle = origBounds.inflate(6).bottomRight;
        final drag = await tester.startGesture(
          brHandle,
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await drag.moveTo(brHandle + const Offset(100, 100));
        await drag.up();
        await tester.pumpAndSettle();

        final nextBounds = ctrl.strokes.single.bounds;
        expect(nextBounds.width, greaterThan(origBounds.width + 60));
        expect(nextBounds.height, greaterThan(origBounds.height + 60));

        // 1 único undo restaura o tamanho exato anterior
        ctrl.undo();
        await tester.pumpAndSettle();
        expect(ctrl.strokes.single.bounds.width, closeTo(origBounds.width, 0.5));
      },
    );

    test('Régua suporta ângulo matemático e modos 15°, 45°, Livre e Fixo', () {
      const origin = Offset(200, 300);

      // 30° para cima (no modo step15)
      final r15 = InkStroke.computeRulerEnd(
        origin,
        const Offset(288, 250), // ~29.6°
        snapMode: RulerSnapMode.step15,
      );
      expect(r15.snapped, isTrue);
      expect(r15.angleDeg, closeTo(30.0, 0.01));
      expect(r15.formattedAngle, '30°');

      // 45° para cima (no modo step45)
      final r45 = InkStroke.computeRulerEnd(
        origin,
        const Offset(272, 230), // ~44.2°
        snapMode: RulerSnapMode.step45,
      );
      expect(r45.snapped, isTrue);
      expect(r45.angleDeg, closeTo(45.0, 0.01));

      // Livre mantém o ângulo exato sem snap
      final rFree = InkStroke.computeRulerEnd(
        origin,
        const Offset(288, 250),
        snapMode: RulerSnapMode.free,
      );
      expect(rFree.snapped, isFalse);

      // Fixo trava no ângulo definido (60°)
      final rFixed = InkStroke.computeRulerEnd(
        origin,
        const Offset(300, 290),
        snapMode: RulerSnapMode.fixed,
        fixedAngleDeg: 60.0,
      );
      expect(rFixed.snapped, isTrue);
      expect(rFixed.angleDeg, closeTo(60.0, 0.01));
      expect(rFixed.end.dy, lessThan(origin.dy));
    });

    testWidgets(
      'Mobile (360×740): dedo largo (radiusMajor 30) desenha, recupera de ponteiro órfão e alterna régua sem overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var strokes = <InkStroke>[];
        await tester.pumpWidget(
          MaterialApp(
            home: DrawingPad(
              initial: const [],
              initialDrawWithFinger: true,
              onChanged: (next) => strokes = next,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final center =
            tester.getCenter(find.byKey(const ValueKey('drawing-input')));

        // 1. Toque normal de polegar/dedo em Android (antes rejeitado como palma)
        await tester.sendEventToBinding(
          PointerDownEvent(
            pointer: 101,
            kind: PointerDeviceKind.touch,
            position: center - const Offset(40, 0),
            radiusMajor: 30,
            size: 0.25,
            timeStamp: const Duration(seconds: 1),
          ),
        );
        await tester.sendEventToBinding(
          PointerMoveEvent(
            pointer: 101,
            kind: PointerDeviceKind.touch,
            position: center + const Offset(40, 10),
            radiusMajor: 30,
            size: 0.25,
            timeStamp: const Duration(milliseconds: 1050),
          ),
        );
        await tester.sendEventToBinding(
          PointerUpEvent(
            pointer: 101,
            kind: PointerDeviceKind.touch,
            position: center + const Offset(40, 10),
            radiusMajor: 30,
            size: 0.25,
            timeStamp: const Duration(milliseconds: 1100),
          ),
        );
        await tester.pumpAndSettle();
        expect(strokes.length, 1);

        // 2. Ponteiro órfão/cancelado não impede o próximo traço
        await tester.sendEventToBinding(
          PointerDownEvent(
            pointer: 202,
            kind: PointerDeviceKind.touch,
            position: center,
            timeStamp: const Duration(seconds: 2),
          ),
        );
        await tester.sendEventToBinding(
          PointerCancelEvent(
            pointer: 202,
            kind: PointerDeviceKind.touch,
            position: center,
            timeStamp: const Duration(milliseconds: 2050),
          ),
        );
        await tester.sendEventToBinding(
          PointerDownEvent(
            pointer: 203,
            kind: PointerDeviceKind.touch,
            position: center - const Offset(30, 30),
            timeStamp: const Duration(seconds: 3),
          ),
        );
        await tester.sendEventToBinding(
          PointerMoveEvent(
            pointer: 203,
            kind: PointerDeviceKind.touch,
            position: center + const Offset(30, 30),
            timeStamp: const Duration(milliseconds: 3060),
          ),
        );
        await tester.sendEventToBinding(
          PointerUpEvent(
            pointer: 203,
            kind: PointerDeviceKind.touch,
            position: center + const Offset(30, 30),
            timeStamp: const Duration(milliseconds: 3120),
          ),
        );
        await tester.pumpAndSettle();
        expect(strokes.length, 2);

        // 3. Ponteiro preso sem cancel após timeout (>8s) também é descartado
        await tester.sendEventToBinding(
          PointerDownEvent(
            pointer: 303,
            kind: PointerDeviceKind.touch,
            position: center,
            timeStamp: const Duration(seconds: 4),
          ),
        );
        await tester.sendEventToBinding(
          PointerDownEvent(
            pointer: 304,
            kind: PointerDeviceKind.touch,
            position: center - const Offset(20, 40),
            timeStamp: const Duration(seconds: 15),
          ),
        );
        await tester.sendEventToBinding(
          PointerMoveEvent(
            pointer: 304,
            kind: PointerDeviceKind.touch,
            position: center + const Offset(20, 40),
            timeStamp: const Duration(milliseconds: 15060),
          ),
        );
        await tester.sendEventToBinding(
          PointerUpEvent(
            pointer: 304,
            kind: PointerDeviceKind.touch,
            position: center + const Offset(20, 40),
            timeStamp: const Duration(milliseconds: 15120),
          ),
        );
        await tester.pumpAndSettle();
        expect(strokes.length, 3);

        // 4. Barra estilo desktop no mobile alterna Régua e exibe modos sem overflow
        final rulerBtn = find.byTooltip('Régua (R)');
        await tester.ensureVisible(rulerBtn);
        await tester.pumpAndSettle();
        await tester.tap(rulerBtn);
        await tester.pumpAndSettle();
        expect(find.text('15°'), findsOneWidget);
        expect(find.text('Fixo'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
