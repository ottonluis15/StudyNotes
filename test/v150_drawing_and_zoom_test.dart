import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/presentation/canvas/floating_drawing_layer.dart';
import 'package:study_notes/features/editor/presentation/drawing/drawing_pad.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('v1.5.0 — DrawingPad unificado, cor livre, mesa livre e zoom 20%', () {
    testWidgets(
      'DrawingPad desktop expõe todas as ferramentas, cor livre HEX e zoom até 20%',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        int bgColor = 0xFFFFFFFF;
        DrawingPaperStyle paper = DrawingPaperStyle.blank;

        await tester.pumpWidget(
          MaterialApp(
            home: DrawingPad(
              initial: const [],
              initialPaper: paper,
              initialBackgroundColorArgb: bgColor,
              onChanged: (_) {},
              onPaperChanged: (p) => paper = p,
              onBackgroundColorChanged: (c) => bgColor = c,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Todas as 9 ferramentas do modo Desenhar sobre a folha estão presentes
        for (final tooltip in const [
          'Caneta esferográfica (P)',
          'Caneta tinteiro (T)',
          'Lápis (L)',
          'Marca-texto (M)',
          'Balde (preencher forma) (G)',
          'Borracha de traço (E)',
          'Borracha de precisão (E)',
          'Selecionar e mover (S)',
          'Régua (R)',
        ]) {
          expect(find.byTooltip(tooltip), findsOneWidget);
        }

        // Abre seletor de papel e cor de fundo (preset + HEX livre)
        await tester.tap(find.byTooltip('Papel e cor de fundo').first);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Pontilhado'));
        await tester.pumpAndSettle();
        expect(paper, DrawingPaperStyle.dotted);

        // Seleciona preset escuro
        await tester.tap(find.byKey(const ValueKey('drawing-bg-preset-ff181c24')));
        await tester.pumpAndSettle();
        expect(bgColor, 0xFF181C24);

        // Digita cor personalizada via HEX
        final hexField = find.byKey(const ValueKey('drawing-bg-hex-input'));
        await tester.ensureVisible(hexField);
        await tester.enterText(hexField, '#123456');
        await tester.pumpAndSettle();
        expect(bgColor, 0xFF123456);

        await tester.tap(find.text('Fechar'));
        await tester.pumpAndSettle();

        // Diminui zoom até 20%
        final zoomOut = find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == 'Diminuir zoom',
        );
        for (var i = 0; i < 12; i++) {
          final btn = tester.widget<IconButton>(zoomOut);
          if (btn.onPressed == null) break;
          await tester.tap(zoomOut);
          await tester.pumpAndSettle();
        }
        expect(find.text('20%'), findsOneWidget);
        expect(tester.widget<IconButton>(zoomOut).onPressed, isNull);
      },
    );

    testWidgets(
      'DrawingPad mobile (360×740) exibe barra de pincéis igual à do desktop e zoom até 20%',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        int bgColor = 0xFFFFFFFF;
        await tester.pumpWidget(
          MaterialApp(
            home: DrawingPad(
              initial: const [],
              initialDrawWithFinger: true,
              onChanged: (_) {},
              onBackgroundColorChanged: (c) => bgColor = c,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Barra horizontal completa no topo (igual à do desktop, sem BottomSheet)
        for (final tooltip in const [
          'Caneta esferográfica (P)',
          'Caneta tinteiro (T)',
          'Lápis (L)',
          'Marca-texto (M)',
          'Balde (preencher forma) (G)',
          'Borracha de traço (E)',
          'Borracha de precisão (E)',
          'Selecionar e mover (S)',
          'Régua (R)',
        ]) {
          final btn = find.byTooltip(tooltip);
          expect(btn, findsOneWidget);
        }

        // Apenas um botão de papel/fundo (no cabeçalho, sem duplicar na barra)
        expect(find.byTooltip('Papel e cor de fundo'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Abre seletor de fundo no mobile
        await tester.tap(find.byTooltip('Papel e cor de fundo'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('drawing-bg-preset-ff14332a')));
        await tester.pumpAndSettle();
        expect(bgColor, 0xFF14332A);
        await tester.tap(find.text('Fechar'));
        await tester.pumpAndSettle();

        // Diminui zoom até 20%
        final zoomOut = find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == 'Diminuir zoom',
        );
        for (var i = 0; i < 12; i++) {
          final btn = tester.widget<IconButton>(zoomOut);
          if (btn.onPressed == null) break;
          await tester.tap(zoomOut);
          await tester.pumpAndSettle();
        }
        expect(find.text('20%'), findsOneWidget);
      },
    );

    test(
      'FloatingDrawingItem persiste cor de fundo e coordenadas fora da folha no SQLite',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);

        final subj = await db.subjectDao.createSubject(
          name: 'Cálculo',
          colorHex: '#2563EB',
          iconKey: 'book',
        );
        final noteId = await db.noteDao.createNote(
          subjectId: subj.id,
          title: 'Derivadas',
        );

        const canvas = NoteCanvasDocumentState(
          configBlockId: 'cfg-1',
          inkBlockId: 'ink-1',
          floatingDrawings: [
            FloatingDrawingItem(
              id: 'drw-outside-left',
              x: -520,
              y: -140,
              width: 300,
              height: 220,
              paper: DrawingPaperStyle.grid,
              backgroundColorArgb: 0xFF1E293B,
            ),
            FloatingDrawingItem(
              id: 'drw-outside-right',
              x: 1120,
              y: 260,
              width: 340,
              height: 240,
              paper: DrawingPaperStyle.dotted,
              backgroundColorArgb: 0xFFFEF9C3,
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
        expect(restored.floatingDrawings.length, 2);

        final left = restored.floatingDrawings
            .firstWhere((d) => d.id == 'drw-outside-left');
        expect(left.x, -520);
        expect(left.y, -140);
        expect(left.backgroundColorArgb, 0xFF1E293B);
        expect(left.paper, DrawingPaperStyle.grid);

        final right = restored.floatingDrawings
            .firstWhere((d) => d.id == 'drw-outside-right');
        expect(right.x, 1120);
        expect(right.y, 260);
        expect(right.backgroundColorArgb, 0xFFFEF9C3);
      },
    );

    testWidgets(
      'FloatingDrawingLayer permite mover desenho para fora da folha (x negativo e além da largura)',
      (tester) async {
        var items = const <FloatingDrawingItem>[
          FloatingDrawingItem(
            id: 'free-1',
            x: 60,
            y: 120,
            width: 240,
            height: 180,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, setState) => SizedBox(
                  width: 2400,
                  height: 1200,
                  child: FloatingDrawingLayer(
                    items: items,
                    mode: CanvasEditorMode.objects,
                    pageWidth: 860,
                    pageHeight: 1180,
                    originOffset: const Offset(600, 200),
                    selectedId: 'free-1',
                    isCompact: false,
                    onSelect: (_) {},
                    onChanged: (next) => setState(() => items = next),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Arrasta para fora à esquerda (x negativo)
        await tester.drag(
          find.byKey(const ValueKey('floating-drw-handle-free-1')),
          const Offset(-280, -180),
        );
        await tester.pumpAndSettle();
        expect(items.single.x, closeTo(-220, 2));
        expect(items.single.y, closeTo(-60, 2));
      },
    );

    testWidgets(
      'Editor principal permite reduzir zoom até 20% no Desktop e no Mobile',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final subj = await db.subjectDao.createSubject(
          name: 'Física',
          colorHex: '#0EA5E9',
          iconKey: 'book',
        );
        final noteId = await db.noteDao.createNote(
          subjectId: subj.id,
          title: 'Óptica',
        );

        for (final size in const [Size(1280, 800), Size(360, 740)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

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

          final zoomOut = find.byWidgetPredicate(
            (w) => w is IconButton && w.tooltip == 'Diminuir zoom (Ctrl+-)',
          );
          for (var i = 0; i < 16; i++) {
            final btn = tester.widget<IconButton>(zoomOut);
            if (btn.onPressed == null) break;
            await tester.tap(zoomOut);
            await tester.pumpAndSettle();
          }

          final label = tester
              .widget<Text>(find.byKey(const ValueKey('zoom-percent-label')))
              .data;
          expect(label, '20%');
          expect(tester.widget<IconButton>(zoomOut).onPressed, isNull);

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 1));
        }

        tester.view.reset();
      },
    );
  });
}
