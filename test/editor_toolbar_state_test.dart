import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/features/editor/presentation/editor_toolbar.dart';

void main() {
  testWidgets(
      'barra acompanha o cursor, o estilo de digitação e seleções mistas',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 500);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final editor = EditorState(
        document: Document(
            root: Node(type: PageBlockKeys.type, children: [
      Node(type: HeadingBlockKeys.type, attributes: {
        HeadingBlockKeys.level: 2,
        'delta': [
          {
            'insert': 'abc',
            'attributes': {'bold': true, 'italic': true}
          },
          {'insert': 'xyz'},
        ],
      }),
      Node(type: BulletedListBlockKeys.type, attributes: {
        'delta': [
          {'insert': 'item'}
        ]
      }),
    ])));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: EditorToolbar(
      editorState: editor,
      mediaMenu: const SizedBox(),
      onInsertDrawing: () {},
    ))));
    bool active(String tooltip) =>
        tester
            .widget<IconButton>(find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == tooltip))
            .isSelected ==
        true;
    final bold = 'Negrito (Ctrl+B)',
        italic = 'Itálico (Ctrl+I)',
        underline = 'Sublinhado (Ctrl+U)';
    Future<void> select(int start, int end, {int block = 0}) async {
      editor.selection = Selection(
          start: Position(path: [block], offset: start),
          end: Position(path: [block], offset: end));
      await tester.pump();
    }

    expect(active(bold), isFalse);
    await select(2, 2);
    expect(active(bold), isTrue);
    expect(active(italic), isTrue);
    final h2 = find.ancestor(
        of: find.byTooltip('Título 2'), matching: find.byType(Semantics));
    expect(
        tester
            .widgetList<Semantics>(h2)
            .any((s) => s.properties.selected == true),
        isTrue);
    await tester.tap(find.byTooltip(bold));
    await tester.pump();
    expect(active(bold), isFalse);
    expect(active(italic), isTrue);
    await select(4, 4);
    expect(active(italic), isFalse);
    await tester.tap(find.byTooltip(underline));
    await tester.pump();
    expect(active(underline), isTrue);
    await select(1, 5);
    expect(active(underline), isFalse);
    expect(active(bold), isFalse);
    await editor.toggleAttribute(AppFlowyRichTextKeys.bold);
    await tester.pump();
    expect(active(bold), isTrue);
    await select(1, 1, block: 1);
    expect(active('Lista com marcadores'), isTrue);
    expect(active('Lista numerada'), isFalse);
    expect(active(bold), isFalse);
    editor.selection = null;
    await tester.pump();
    expect(active('Lista com marcadores'), isFalse);
    await tester.pumpWidget(const SizedBox());
    editor.dispose();
    await tester.pump(const Duration(seconds: 1));
  });
}
