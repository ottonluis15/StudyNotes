import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'blocks/code_block_component.dart';
import 'editor_shortcuts.dart';

/// Barra de formatação rica (mobile e desktop): estilos inline, títulos,
/// listas, checklists, citações, bloco de código, divisor, atalhos e undo/redo.
class EditorToolbar extends StatelessWidget {
  const EditorToolbar({
    super.key,
    required this.editorState,
    required this.mediaMenu,
    required this.onInsertDrawing,
    this.isCompact = false,
  });

  final EditorState editorState;
  final Widget mediaMenu;
  final VoidCallback onInsertDrawing;
  final bool isCompact;

  Future<void> _toggleInline(String key) async {
    if (editorState.isDisposed) return;
    if (editorState.selection == null) {
      final root = editorState.document.root;
      Node? target;
      for (var i = root.children.length - 1; i >= 0; i--) {
        if (root.children[i].delta != null) {
          target = root.children[i];
          break;
        }
      }
      if (target != null) {
        editorState.selection = Selection.collapsed(
          Position(path: target.path, offset: target.delta!.length),
        );
      }
    }
    await editorState.toggleAttribute(key);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: editorState.transactionStream,
      builder: (context, _) => ListenableBuilder(
        listenable: Listenable.merge([
          editorState.selectionNotifier,
          editorState.toggledStyleNotifier,
        ]),
        builder: (context, _) => _buildToolbar(context),
      ),
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final selection = editorState.selection;
    final nodes = selection == null
        ? <Node>[]
        : editorState.getNodesInSelection(selection);
    final canUndo = editorState.undoManager.undoStack.isNonEmpty;
    final canRedo = editorState.undoManager.redoStack.isNonEmpty;

    bool blockActive(String type, {int? level}) =>
        nodes.isNotEmpty &&
        nodes.every(
          (node) =>
              node.type == type &&
              (level == null ||
                  node.attributes[HeadingBlockKeys.level] == level),
        );

    bool inlineActive(String key) {
      if (key == AppFlowyRichTextKeys.code &&
          editorState.isStickyStyleActive(key)) {
        return true;
      }
      if (selection == null || nodes.isEmpty) {
        return editorState.toggledStyle[key] == true;
      }
      var range = selection;
      if (range.isCollapsed) {
        if (editorState.toggledStyle.containsKey(key)) {
          return editorState.toggledStyle[key] == true;
        }
        // A digitação herda o estilo do caractere anterior ao cursor.
        if (range.start.offset == 0) return false;
        range = range.copyWith(
          start: range.start.copyWith(offset: range.start.offset - 1),
        );
      }
      return nodes.allSatisfyInSelection(
        range,
        (delta) =>
            delta.isNotEmpty &&
            delta.everyAttributes((attributes) => attributes[key] == true),
      );
    }

    final theme = Theme.of(context);
    final borderSide = BorderSide(
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
    );
    final bar = Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: Container(
        height: isCompact ? 48 : 44,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border(top: borderSide, bottom: borderSide),
        ),
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 6),
          children: [
            mediaMenu,
            _IconBtn('Inserir desenho', Icons.gesture, onInsertDrawing),
            _IconBtn(
              'Desfazer (Ctrl+Z)',
              LucideIcons.undo2,
              canUndo ? () => editorState.undoManager.undo() : null,
            ),
            _IconBtn(
              'Refazer (Ctrl+Y)',
              LucideIcons.redo2,
              canRedo ? () => editorState.undoManager.redo() : null,
            ),
            const _Sep(),
            _IconBtn(
              'Negrito (Ctrl+B)',
              LucideIcons.bold,
              () => _toggleInline(AppFlowyRichTextKeys.bold),
              selected: inlineActive(AppFlowyRichTextKeys.bold),
            ),
            _IconBtn(
              'Itálico (Ctrl+I)',
              LucideIcons.italic,
              () => _toggleInline(AppFlowyRichTextKeys.italic),
              selected: inlineActive(AppFlowyRichTextKeys.italic),
            ),
            _IconBtn(
              'Sublinhado (Ctrl+U)',
              LucideIcons.underline,
              () => _toggleInline(AppFlowyRichTextKeys.underline),
              selected: inlineActive(AppFlowyRichTextKeys.underline),
            ),
            _IconBtn(
              'Código inline',
              LucideIcons.terminal,
              () => _toggleInline(AppFlowyRichTextKeys.code),
              selected: inlineActive(AppFlowyRichTextKeys.code),
            ),
            _IconBtn(
              'Bloco de código',
              LucideIcons.code,
              () => insertCodeBlock(editorState),
              selected: blockActive(CodeBlockKeys.type),
            ),
            const _Sep(),
            _TextBtn(
              'Título 1',
              'H1',
              blockActive(HeadingBlockKeys.type, level: 1),
              () => toggleBlockType(
                editorState,
                HeadingBlockKeys.type,
                extra: {HeadingBlockKeys.level: 1},
              ),
            ),
            _TextBtn(
              'Título 2',
              'H2',
              blockActive(HeadingBlockKeys.type, level: 2),
              () => toggleBlockType(
                editorState,
                HeadingBlockKeys.type,
                extra: {HeadingBlockKeys.level: 2},
              ),
            ),
            _TextBtn(
              'Título 3',
              'H3',
              blockActive(HeadingBlockKeys.type, level: 3),
              () => toggleBlockType(
                editorState,
                HeadingBlockKeys.type,
                extra: {HeadingBlockKeys.level: 3},
              ),
            ),
            _TextBtn(
              'Parágrafo',
              'P',
              blockActive(ParagraphBlockKeys.type),
              () => toggleBlockType(editorState, ParagraphBlockKeys.type),
            ),
            const _Sep(),
            _IconBtn(
              'Lista com marcadores',
              LucideIcons.list,
              () => toggleBlockType(editorState, BulletedListBlockKeys.type),
              selected: blockActive(BulletedListBlockKeys.type),
            ),
            _IconBtn(
              'Lista numerada',
              LucideIcons.listOrdered,
              () => toggleBlockType(editorState, NumberedListBlockKeys.type),
              selected: blockActive(NumberedListBlockKeys.type),
            ),
            _IconBtn(
              'Checklist',
              LucideIcons.listTodo,
              () => toggleBlockType(
                editorState,
                TodoListBlockKeys.type,
                extra: {TodoListBlockKeys.checked: false},
              ),
              selected: blockActive(TodoListBlockKeys.type),
            ),
            _IconBtn(
              'Citação',
              LucideIcons.quote,
              () => toggleBlockType(editorState, QuoteBlockKeys.type),
              selected: blockActive(QuoteBlockKeys.type),
            ),
            _IconBtn(
              'Divisor',
              LucideIcons.minus,
              () => insertDividerBlock(editorState),
            ),
            if (!isCompact) ...[
              const _Sep(),
              _IconBtn(
                'Atalhos do editor',
                LucideIcons.keyboard,
                () => showEditorShortcutsDialog(context),
              ),
            ],
          ],
        ),
      ),
    );
    return isCompact ? SafeArea(top: false, child: bar) : bar;
  }
}

class _IconBtn extends StatelessWidget {
  const _IconBtn(this.tooltip, this.icon, this.onPressed, {this.selected});

  final bool? selected;
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      isSelected: selected,
      style: selected == true
          ? IconButton.styleFrom(
              backgroundColor: colors.primaryContainer,
              foregroundColor: colors.onPrimaryContainer,
            )
          : null,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 17),
      onPressed: onPressed,
    );
  }
}

class _TextBtn extends StatelessWidget {
  const _TextBtn(this.tooltip, this.label, this.selected, this.onPressed);

  final bool selected;
  final String tooltip;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: tooltip,
        child: TextButton(
          style: TextButton.styleFrom(
            backgroundColor:
                selected ? theme.colorScheme.primaryContainer : null,
            foregroundColor: selected
                ? theme.colorScheme.onPrimaryContainer
                : theme.colorScheme.onSurface,
            minimumSize: const Size(32, 32),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            textStyle: theme.textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          onPressed: onPressed,
          child: Text(label),
        ),
      ),
    );
  }
}

class _Sep extends StatelessWidget {
  const _Sep();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      child: VerticalDivider(
        width: 1,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
    );
  }
}
