import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/presentation/canvas/floating_drawing_layer.dart';
import 'package:study_notes/features/editor/presentation/drawing/drawing_pad.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';
import 'package:study_notes/features/settings/presentation/settings_page.dart';
import 'package:study_notes/features/tutorial/presentation/tutorial_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('v1.4.0 — Sticky code inline, desenhos flutuantes, busca e zoom', () {
    late AppDatabase db;
    late String noteId;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      final subj = await db.subjectDao.createSubject(
        name: 'Engenharia',
        colorHex: '#2563EB',
        iconKey: 'code',
      );
      noteId = await db.noteDao.createNote(
        subjectId: subj.id,
        title: 'Estruturas',
      );
    });

    tearDown(() => db.close());

    testWidgets(
      'Código inline permanece travado até ser desativado manualmente',
      (tester) async {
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
        editorState.selection =
            Selection.collapsed(Position(path: [0], offset: 0));
        await tester.pump();

        // Ativa código inline
        await tester.tap(find.byTooltip('Código inline'));
        await tester.pump();
        expect(editorState.isStickyStyleActive(AppFlowyRichTextKeys.code), isTrue);

        // Simula digitação de várias palavras com espaço mudando a seleção
        final node = editorState.document.root.children.first;
        await editorState.apply(
          editorState.transaction
            ..insertText(
              node,
              0,
              'int x',
              toggledAttributes: editorState.toggledStyle,
            ),
        );
        editorState.selection =
            Selection.collapsed(Position(path: [0], offset: 5));
        await tester.pump();

        expect(editorState.isStickyStyleActive(AppFlowyRichTextKeys.code), isTrue);
        expect(editorState.toggledStyle[AppFlowyRichTextKeys.code], isTrue);

        // Desativa código inline manualmente
        await tester.tap(find.byTooltip('Código inline'));
        await tester.pump();
        expect(editorState.isStickyStyleActive(AppFlowyRichTextKeys.code), isFalse);
        expect(editorState.toggledStyle[AppFlowyRichTextKeys.code], isFalse);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );

    testWidgets(
      'FloatingDrawingLayer permite mover e redimensionar livremente',
      (tester) async {
        var items = <FloatingDrawingItem>[
          const FloatingDrawingItem(
            id: 'd1',
            x: 100,
            y: 120,
            width: 300,
            height: 200,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, setState) => SizedBox(
                  width: 860,
                  height: 800,
                  child: FloatingDrawingLayer(
                    items: items,
                    mode: CanvasEditorMode.text,
                    pageWidth: 860,
                    pageHeight: 800,
                    selectedId: 'd1',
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

        // Arrasta barra superior para mover
        await tester.drag(
          find.byKey(const ValueKey('floating-drw-handle-d1')),
          const Offset(80, 60),
        );
        await tester.pumpAndSettle();
        expect(items.single.x, closeTo(180, 2));
        expect(items.single.y, closeTo(180, 2));

        // Redimensiona pelo canto inferior direito
        await tester.drag(
          find.byKey(const ValueKey('floating-drw-resize-br-d1')),
          const Offset(100, 80),
        );
        await tester.pumpAndSettle();
        expect(items.single.width, closeTo(400, 2));
        expect(items.single.height, closeTo(280, 2));
      },
    );

    testWidgets('DrawingPad possui controles de zoom funcionais', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DrawingPad(
            initial: const [],
            initialPaper: DrawingPaperStyle.blank,
            initialDrawWithFinger: true,
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);

      await tester.tap(find.byTooltip('Aumentar zoom'));
      await tester.pumpAndSettle();
      expect(find.text('125%'), findsOneWidget);

      await tester.tap(find.byTooltip('Diminuir zoom'));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);

      await tester.tap(find.byTooltip('Aumentar zoom'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ajustar zoom'));
      await tester.pumpAndSettle();
      expect(find.text('100%'), findsOneWidget);
    });

    testWidgets(
      'Pesquisar folha salta por número e filtra por texto contido',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 820);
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

        // Cria Folha 2 e Folha 3
        await tester.tap(find.text('Nova folha'));
        await tester.pumpAndSettle();
        final ed2 = tester
            .widget<AppFlowyEditor>(find.byType(AppFlowyEditor))
            .editorState;
        await ed2.apply(
          ed2.transaction..insertText(ed2.document.root.children.first, 0, 'Termodinâmica aplicada'),
        );
        await tester.pump();

        await tester.tap(find.text('Nova folha'));
        await tester.pumpAndSettle();
        expect(find.text('Folha 3 / 3'), findsOneWidget);

        // Abre pesquisa de folha e filtra por texto da Folha 2
        await tester.tap(find.byTooltip('Pesquisar folha'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Buscar por texto ou nº da folha (ex.: 3)...'),
          'termodinamica',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Folha 2'));
        await tester.pumpAndSettle();
        expect(find.text('Folha 2 / 3'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );

    testWidgets(
      'Mobile (360×740): sem papel duplicado, sem atalhos de PC e zoom legível multi-folha',
      (tester) async {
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

        // Sem botão de atalhos de teclado na barra de texto mobile
        expect(find.byTooltip('Atalhos do editor'), findsNothing);

        // No modo Caneta, apenas 1 botão de Papel e cor de fundo (o da barra superior)
        await tester.tap(find.byTooltip('Modo Desenhar sobre a folha (Alt+2)'));
        await tester.pumpAndSettle();
        expect(find.byIcon(LucideIcons.notebookText), findsOneWidget);

        // Cria 3 folhas e alterna para Lado a lado: zoom permanece legível (>= 35%)
        await tester.tap(find.byTooltip('Adicionar nova folha (Ctrl+Alt+N)'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Adicionar nova folha (Ctrl+Alt+N)'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Exibição: Individual'));
        await tester.pumpAndSettle(); // vertical
        await tester.tap(find.byTooltip('Exibição: Uma embaixo da outra'));
        await tester.pumpAndSettle(); // sideBySide

        final zoomText = tester
            .widget<Text>(find.byKey(const ValueKey('zoom-percent-label')))
            .data!;
        final percent = int.parse(zoomText.replaceAll('%', ''));
        expect(percent, greaterThanOrEqualTo(35));

        // Tutorial e Configurações no mobile não exibem atalhos de computador
        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: TutorialPage()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Atalhos (Ctrl+;)'), findsNothing);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: SettingsPage()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Atalhos de teclado (Desktop)'), findsNothing);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  });
}
