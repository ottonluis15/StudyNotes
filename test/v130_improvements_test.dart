import 'dart:math' as math;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/stroke_smoothing.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/presentation/blocks/code_block_component.dart';
import 'package:study_notes/features/editor/presentation/drawing/drawing_pad.dart';
import 'package:study_notes/features/editor/presentation/editor_toolbar.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('Orientação retrato/paisagem e QuickShape triângulo', () {
    test('NotePageConfig alterna retrato/paisagem e serializa corretamente', () {
      const portrait = NotePageConfig();
      expect(portrait.orientation, PageOrientation.portrait);
      expect(portrait.pageWidth, kUnifiedPageWidth);
      expect(portrait.pageHeight, kUnifiedPageMinHeight);

      final landscape = portrait.withOrientation(PageOrientation.landscape);
      expect(landscape.orientation, PageOrientation.landscape);
      expect(landscape.pageWidth, kUnifiedLandscapeWidth);
      expect(landscape.pageHeight, kUnifiedLandscapeMinHeight);

      final restored = NotePageConfig.fromJson(landscape.toJson());
      expect(restored, landscape);

      final backToPortrait = restored.withOrientation(PageOrientation.portrait);
      expect(backToPortrait.orientation, PageOrientation.portrait);
      expect(backToPortrait.pageWidth, kUnifiedPageWidth);
      expect(backToPortrait.pageHeight, kUnifiedPageMinHeight);
    });

    test('QuickShapeRecognizer reconhece triângulo (e mantém círculo/retângulo)', () {
      List<InkPoint> samplePoly(List<Offset> verts, {double jitter = 1.5}) {
        final out = <InkPoint>[];
        for (var i = 0; i < verts.length - 1; i++) {
          for (var s = 0; s < 12; s++) {
            final t = s / 12.0;
            final base = Offset.lerp(verts[i], verts[i + 1], t)!;
            final noise = Offset(
              math.sin((i * 12 + s) * 1.7) * jitter,
              math.cos((i * 12 + s) * 1.3) * jitter,
            );
            out.add(InkPoint(base + noise, 0.5, 0.0, 0.0));
          }
        }
        out.add(InkPoint(verts.last, 0.5, 0.0, 0.0));
        return out;
      }

      // 1. Triângulo desenhado à mão
      final triRaw = samplePoly(const [
        Offset(200, 60),
        Offset(340, 260),
        Offset(60, 260),
        Offset(202, 62),
      ]);
      final triSnapped = QuickShapeRecognizer.recognize(triRaw);
      expect(triSnapped, isNotNull);
      // Todos os pontos do triângulo reconhecido devem ficar longe do canto
      // superior esquerdo da bounding box (onde um retângulo passaria).
      final nearTopLeftCorner = triSnapped!
          .where((p) => (p.position - const Offset(60, 60)).distance < 25)
          .length;
      expect(nearTopLeftCorner, 0);
      // Fecha o polígono (primeiro == último ponto).
      expect(
        (triSnapped.first.position - triSnapped.last.position).distance,
        lessThan(2.0),
      );

      // 2. Círculo ainda é reconhecido como círculo (49 pontos)
      final circleRaw = [
        for (var i = 0; i <= 40; i++)
          InkPoint(
            Offset(
              200 + 80 * math.cos(2 * math.pi * i / 40),
              200 + 80 * math.sin(2 * math.pi * i / 40),
            ),
            0.5,
            0.0,
            0.0,
          ),
      ];
      final circleSnapped = QuickShapeRecognizer.recognize(circleRaw);
      expect(circleSnapped, isNotNull);
      expect(circleSnapped!.length, 49);

      // 3. Retângulo ainda é reconhecido como retângulo (toca o canto superior esquerdo)
      final rectRaw = samplePoly(const [
        Offset(60, 60),
        Offset(320, 60),
        Offset(320, 240),
        Offset(60, 240),
        Offset(61, 61),
      ]);
      final rectSnapped = QuickShapeRecognizer.recognize(rectRaw);
      expect(rectSnapped, isNotNull);
      expect(
        rectSnapped!
            .any((p) => (p.position - const Offset(60, 60)).distance < 5),
        isTrue,
      );
    });
  });

  group('Código inline, programação mobile, inserir desenho e HUD sem overlap', () {
    late AppDatabase db;
    late String noteId;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      final subj = await db.subjectDao.createSubject(
        name: 'Computação',
        colorHex: '#2563EB',
        iconKey: 'code',
      );
      noteId = await db.noteDao.createNote(
        subjectId: subj.id,
        title: 'Algoritmos',
      );
    });

    tearDown(() => db.close());

    testWidgets('Código inline ativa no 1º clique em linha vazia e aplica em seleção', (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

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

      final editorState = tester
          .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
          .editorState;
      // Posiciona cursor no início da linha vazia (offset 0)
      editorState.selection = Selection.collapsed(Position(path: [0], offset: 0));
      await tester.pump();

      // 1º clique em Código inline ativa imediatamente (sem exigir duplo clique)
      await tester.tap(find.byTooltip('Código inline'));
      await tester.pump();
      expect(editorState.toggledStyle[AppFlowyRichTextKeys.code], isTrue);

      // Também funciona ao selecionar texto existente
      final tx = editorState.transaction
        ..insertText(editorState.document.root.children.first, 0, 'print(x)');
      await editorState.apply(tx);
      editorState.selection = Selection(
        start: Position(path: [0], offset: 0),
        end: Position(path: [0], offset: 8),
      );
      await tester.pump();

      await tester.tap(find.byTooltip('Código inline'));
      await tester.pump();
      final delta = editorState.document.root.children.first.delta!;
      expect(
        delta.everyAttributes((a) => a[AppFlowyRichTextKeys.code] == true),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Mobile (360×740): modo paisagem, bloco de código, inserir desenho e zoom sem overlap', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            localizationsDelegates: const [
              AppFlowyEditorLocalizations.delegate,
            ],
            home: NoteEditorPage(noteId: noteId),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 1. Adiciona uma 2ª folha e verifica que a pílula de folhas não sobrepõe a de zoom
      await tester.tap(find.byTooltip('Adicionar nova folha (Ctrl+Alt+N)'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final pageRect = tester.getRect(find.text('2/2'));
      final zoomRect = tester.getRect(find.byTooltip('Diminuir zoom (Ctrl+-)'));
      expect(pageRect.right, lessThanOrEqualTo(zoomRect.left));

      // 2. Troca a folha para modo Paisagem pelo painel de papel
      await tester.tap(find.byTooltip('Papel e cor de fundo (Ctrl+Shift+P)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paisagem'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Orientação da folha'))).pop();
      await tester.pumpAndSettle();

      final sheetBox = tester.getSize(find.byKey(const ValueKey('sheet-page-1')));
      expect(sheetBox.width, greaterThan(sheetBox.height));

      // 3. Botão de programação (Bloco de código) funciona no mobile
      await tester.drag(find.byType(EditorToolbar), const Offset(-160, 0));
      await tester.pumpAndSettle();
      final codeBtn = find.byTooltip('Bloco de código');
      await tester.ensureVisible(codeBtn);
      await tester.pumpAndSettle();
      await tester.tap(codeBtn);
      await tester.pumpAndSettle();
      expect(find.byType(CodeBlockComponentWidget), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 4. Inserir desenho no mobile abre o DrawingPad pronto para desenhar com o dedo
      tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(EditorToolbar),
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      final drawBtn = find.byTooltip('Inserir desenho');
      await tester.ensureVisible(drawBtn);
      await tester.pumpAndSettle();
      await tester.tap(drawBtn);
      await tester.pumpAndSettle();
      expect(find.byType(DrawingPad), findsOneWidget);

      final padCanvas = find.byKey(const ValueKey('drawing-input'));
      final center = tester.getCenter(padCanvas);
      final finger = await tester.createGesture();
      await finger.down(center, timeStamp: const Duration(seconds: 2));
      await finger.moveBy(
        const Offset(60, 25),
        timeStamp: const Duration(seconds: 2),
      );
      await finger.up(timeStamp: const Duration(seconds: 2));
      await tester.pump();

      await tester.tap(find.byTooltip('Voltar à nota'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));

      final savedRows = await db.noteDao.getBlocksForNote(noteId);
      final canvasState = DocumentMapper.extractCanvasState(savedRows);
      expect(canvasState.extraPages.single.pageConfig.orientation, PageOrientation.landscape);
    });
  });
}
