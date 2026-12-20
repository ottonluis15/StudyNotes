import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/presentation/blocks/code_block_component.dart';
import 'package:study_notes/features/editor/presentation/canvas/paper_background_painter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v1.6.0 — Alinhamento do bloco de código no papel pautado', () {
    for (final step in [32.0, 24.0]) {
      testWidgets(
        'Altura do bloco de código e topo do parágrafo seguinte são múltiplos exatos de $step px',
        (tester) async {
          tester.view.physicalSize = const Size(900, 1000);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final doc = Document.blank()
            ..insert(
              [0],
              [
                paragraphNode(text: 'Linha antes do código'),
                Node(
                  type: CodeBlockKeys.type,
                  attributes: const {
                    CodeBlockKeys.code: 'print("oi");\nprint("tudo bem");',
                    CodeBlockKeys.language: 'dart',
                  },
                ),
                paragraphNode(text: 'Linha depois do código'),
              ],
            );
          final editorState = EditorState(document: doc);
          addTearDown(editorState.dispose);

          final config = NotePageConfig(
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

          final builders = {
            ...standardBlockComponentBuilderMap,
            ParagraphBlockKeys.type: ParagraphBlockComponentBuilder(
              configuration: zeroPadConfig,
            ),
            CodeBlockKeys.type: CodeBlockComponentBuilder(
              editorState: editorState,
              configuration: zeroPadConfig,
              lineSpacing: lineMetrics.step,
            ),
          };

          final editorStyle = EditorStyle.desktop(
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
          );

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 720,
                  height: 900,
                  child: AppFlowyEditor(
                    editorState: editorState,
                    editorStyle: editorStyle,
                    blockComponentBuilders: builders,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final codeFinder = find.byType(CodeBlockComponentWidget);
          final codeSize = tester.getSize(codeFinder);
          expect(
            (codeSize.height / lineMetrics.step).round() * lineMetrics.step,
            closeTo(codeSize.height, 0.01),
            reason:
                'Altura inicial do CodeBlock (${codeSize.height}) deve ser múltipla de ${lineMetrics.step}',
          );

          final topBefore = tester
              .getTopLeft(find.text('Linha antes do código', findRichText: true))
              .dy;
          final topAfter = tester
              .getTopLeft(
                find.text('Linha depois do código', findRichText: true),
              )
              .dy;
          final delta = topAfter - topBefore;
          expect(
            (delta / lineMetrics.step).round() * lineMetrics.step,
            closeTo(delta, 0.01),
            reason:
                'Distância vertical ($delta) entre parágrafo antes e depois do CodeBlock deve ser múltipla de ${lineMetrics.step}',
          );

          // Adiciona várias linhas dentro do código e confirma que continua alinhado
          final codeField = find.descendant(
            of: codeFinder,
            matching: find.byType(TextField),
          );
          await tester.enterText(
            codeField,
            'l1();\nl2();\nl3();\nl4();\nl5();\nl6();\nl7();',
          );
          await tester.pumpAndSettle();

          final grownSize = tester.getSize(codeFinder);
          expect(grownSize.height, greaterThan(codeSize.height));
          expect(
            (grownSize.height / lineMetrics.step).round() * lineMetrics.step,
            closeTo(grownSize.height, 0.01),
            reason:
                'Altura expandida do CodeBlock (${grownSize.height}) deve continuar múltipla de ${lineMetrics.step}',
          );

          final topAfterGrow = tester
              .getTopLeft(
                find.text('Linha depois do código', findRichText: true),
              )
              .dy;
          final deltaGrow = topAfterGrow - topBefore;
          expect(
            (deltaGrow / lineMetrics.step).round() * lineMetrics.step,
            closeTo(deltaGrow, 0.01),
            reason:
                'Distância vertical após crescer ($deltaGrow) deve continuar múltipla de ${lineMetrics.step}',
          );
        },
      );
    }
  });

  group('v1.6.0 — Tocar em área vazia foca última linha e abre teclado', () {
    testWidgets(
      'Android (360×740): tocar abaixo do texto foca fim da última linha e chama TextInput.show (inclusive ao reabrir e após bloco de código)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var showCalls = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.textInput, (call) async {
          if (call.method == 'TextInput.show') {
            showCalls++;
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.textInput, null);
        });

        final doc = Document.blank()
          ..insert(
            [0],
            [
              paragraphNode(text: 'Primeira linha'),
              paragraphNode(text: 'Ultima linha'),
            ],
          );
        final editorState = EditorState(document: doc);
        addTearDown(editorState.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 700,
                child: AppFlowyEditor(
                  editorState: editorState,
                  editorStyle: const EditorStyle.mobile(
                    padding: EdgeInsets.symmetric(horizontal: 24),
                  ),
                  blockComponentBuilders: {
                    ...standardBlockComponentBuilderMap,
                    CodeBlockKeys.type:
                        CodeBlockComponentBuilder(editorState: editorState),
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Toca em área vazia bem abaixo da última linha
        await tester.tapAt(const Offset(180, 560));
        await tester.pumpAndSettle();

        expect(editorState.selection, isNotNull);
        expect(editorState.selection!.isCollapsed, isTrue);
        expect(editorState.selection!.start.path, [1]);
        expect(editorState.selection!.start.offset, 'Ultima linha'.length);
        expect(showCalls, greaterThanOrEqualTo(1));

        // Toca novamente com a seleção já no final da última linha (reabrir teclado)
        final prevShows = showCalls;
        await tester.tapAt(const Offset(180, 580));
        await tester.pumpAndSettle();
        expect(showCalls, greaterThan(prevShows));

        // Caso último bloco seja não-texto (bloco de código): cria parágrafo ao final
        final tx = editorState.transaction
          ..insertNode(
            [2],
            Node(
              type: CodeBlockKeys.type,
              attributes: const {
                CodeBlockKeys.code: 'int x = 1;',
                CodeBlockKeys.language: 'dart',
              },
            ),
          );
        await editorState.apply(tx);
        await tester.pumpAndSettle();

        final showsBeforeCodeTap = showCalls;
        await tester.tapAt(const Offset(180, 620));
        await tester.pumpAndSettle();

        expect(editorState.document.root.children.length, 4);
        expect(
          editorState.document.root.children.last.type,
          ParagraphBlockKeys.type,
        );
        expect(editorState.selection, Selection.collapsed(Position(path: [3], offset: 0)));
        expect(showCalls, greaterThan(showsBeforeCodeTap));
      },
    );

    testWidgets(
      'Desktop (1280×800): clicar em área vazia abaixo do texto posiciona cursor no final da última linha',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final doc = Document.blank()
          ..insert(
            [0],
            [
              paragraphNode(text: 'Resumo desktop'),
            ],
          );
        final editorState = EditorState(document: doc);
        addTearDown(editorState.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 700,
                child: AppFlowyEditor(
                  editorState: editorState,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tapAt(const Offset(400, 520));
        await tester.pumpAndSettle();

        expect(editorState.selection, isNotNull);
        expect(editorState.selection!.isCollapsed, isTrue);
        expect(editorState.selection!.start.path, [0]);
        expect(editorState.selection!.start.offset, 'Resumo desktop'.length);
      },
    );
  });
}
