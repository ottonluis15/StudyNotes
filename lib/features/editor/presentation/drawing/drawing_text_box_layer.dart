import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../domain/ink_stroke.dart';
import '../canvas/page_ink_layer.dart';

const List<({String label, int? argb})> kTextBoxBackgroundOptions = [
  (label: 'Transparente', argb: null),
  (label: 'Claro', argb: 0xE6FFFFFF),
  (label: 'Creme', argb: 0xF2FEF9C3),
  (label: 'Escuro', argb: 0xDD1E293B),
];

/// Abre o editor de caixa de texto dentro do `DrawingPad` (BottomSheet no
/// Android/Mobile e AlertDialog no Desktop). Retorna `null` se cancelado ou vazio.
Future<DrawingTextBox?> showDrawingTextBoxEditor(
  BuildContext context, {
  required DrawingTextBox initial,
  required bool isDarkCanvas,
}) async {
  final isCompact = Breakpoints.isCompact(context);
  if (isCompact) {
    return showModalBottomSheet<DrawingTextBox>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.88,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: _DrawingTextBoxEditorBody(
                initial: initial,
                isDarkCanvas: isDarkCanvas,
              ),
            ),
          ),
        ),
      ),
    );
  }
  return showDialog<DrawingTextBox>(
    context: context,
    builder: (ctx) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 620),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: _DrawingTextBoxEditorBody(
            initial: initial,
            isDarkCanvas: isDarkCanvas,
          ),
        ),
      ),
    ),
  );
}

class _DrawingTextBoxEditorBody extends StatefulWidget {
  const _DrawingTextBoxEditorBody({
    required this.initial,
    required this.isDarkCanvas,
  });

  final DrawingTextBox initial;
  final bool isDarkCanvas;

  @override
  State<_DrawingTextBoxEditorBody> createState() =>
      _DrawingTextBoxEditorBodyState();
}

class _DrawingTextBoxEditorBodyState extends State<_DrawingTextBoxEditorBody> {
  late final TextEditingController _textCtrl =
      TextEditingController(text: widget.initial.text);
  late double _fontSize = widget.initial.fontSize;
  late int _colorArgb = widget.initial.colorArgb;
  late bool _bold = widget.initial.bold;
  late bool _italic = widget.initial.italic;
  late int? _backgroundArgb = widget.initial.backgroundArgb;

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final trimmed = _textCtrl.text.trimRight();
    if (trimmed.trim().isEmpty) {
      Navigator.of(context).pop(null);
      return;
    }
    Navigator.of(context).pop(
      widget.initial.copyWith(
        text: trimmed,
        fontSize: _fontSize,
        colorArgb: _colorArgb,
        bold: _bold,
        italic: _italic,
        backgroundArgb: _backgroundArgb,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final previewBg = _backgroundArgb != null
        ? Color(_backgroundArgb!)
        : (widget.isDarkCanvas
            ? const Color(0xFF181C24)
            : const Color(0xFFFFFFFF));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(LucideIcons.type, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.initial.text.isEmpty
                    ? 'Nova caixa de texto'
                    : 'Editar caixa de texto',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: previewBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.outlineVariant),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: TextField(
            key: const ValueKey('drawing-textbox-input'),
            controller: _textCtrl,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            style: TextStyle(
              fontSize: _fontSize.clamp(14.0, 28.0),
              color: Color(_colorArgb),
              fontWeight: _bold ? FontWeight.w700 : FontWeight.w400,
              fontStyle: _italic ? FontStyle.italic : FontStyle.normal,
            ),
            decoration: InputDecoration(
              hintText: 'Digite o texto...',
              hintStyle: TextStyle(
                color: previewBg.computeLuminance() < 0.42
                    ? Colors.white54
                    : Colors.black38,
              ),
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
        const SizedBox(height: 14),
        // Tamanho da fonte, negrito e itálico
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Diminuir fonte',
                    visualDensity: VisualDensity.compact,
                    constraints:
                        const BoxConstraints(minWidth: 34, minHeight: 34),
                    padding: EdgeInsets.zero,
                    icon: const Icon(LucideIcons.minus, size: 15),
                    onPressed: _fontSize <= 12
                        ? null
                        : () => setState(
                              () => _fontSize =
                                  (_fontSize - 2).clamp(12.0, 72.0).toDouble(),
                            ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      '${_fontSize.round()} px',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Aumentar fonte',
                    visualDensity: VisualDensity.compact,
                    constraints:
                        const BoxConstraints(minWidth: 34, minHeight: 34),
                    padding: EdgeInsets.zero,
                    icon: const Icon(LucideIcons.plus, size: 15),
                    onPressed: _fontSize >= 72
                        ? null
                        : () => setState(
                              () => _fontSize =
                                  (_fontSize + 2).clamp(12.0, 72.0).toDouble(),
                            ),
                  ),
                ],
              ),
            ),
            FilterChip(
              label: const Text('Negrito'),
              avatar: const Icon(LucideIcons.bold, size: 14),
              selected: _bold,
              visualDensity: VisualDensity.compact,
              onSelected: (v) => setState(() => _bold = v),
            ),
            FilterChip(
              label: const Text('Itálico'),
              avatar: const Icon(LucideIcons.italic, size: 14),
              selected: _italic,
              visualDensity: VisualDensity.compact,
              onSelected: (v) => setState(() => _italic = v),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Cor do texto', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in PageInkController.palette.entries)
              Tooltip(
                message: entry.value,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => setState(() => _colorArgb = entry.key),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Color(entry.key),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _colorArgb == entry.key
                            ? scheme.primary
                            : scheme.outlineVariant,
                        width: _colorArgb == entry.key ? 3.0 : 1.2,
                      ),
                    ),
                    child: _colorArgb == entry.key
                        ? Icon(
                            Icons.check,
                            size: 14,
                            color: Color(entry.key).computeLuminance() < 0.42
                                ? Colors.white
                                : Colors.black87,
                          )
                        : null,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Fundo da caixa', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in kTextBoxBackgroundOptions)
              ChoiceChip(
                label: Text(option.label),
                selected: _backgroundArgb == option.argb,
                visualDensity: VisualDensity.compact,
                onSelected: (_) =>
                    setState(() => _backgroundArgb = option.argb),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(null),
              child: const Text('Cancelar'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('drawing-textbox-save'),
              onPressed: _save,
              child: const Text('Salvar'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Camada interativa de caixas de texto dentro do `DrawingPad` (`1000 × 720`).
/// Só intercepta toques em cima de uma caixa; o restante da lousa permanece
/// 100% livre para pincéis, balde, borracha e régua.
class DrawingTextBoxLayer extends StatefulWidget {
  const DrawingTextBoxLayer({
    super.key,
    required this.boxes,
    required this.selectedId,
    required this.onSelect,
    required this.onEdit,
    required this.onChanged,
    required this.onDuplicate,
    required this.onDelete,
  });

  final List<DrawingTextBox> boxes;
  final String? selectedId;
  final ValueChanged<String?> onSelect;
  final ValueChanged<DrawingTextBox> onEdit;
  final ValueChanged<List<DrawingTextBox>> onChanged;
  final ValueChanged<DrawingTextBox> onDuplicate;
  final ValueChanged<String> onDelete;

  @override
  State<DrawingTextBoxLayer> createState() => _DrawingTextBoxLayerState();
}

class _DrawingTextBoxLayerState extends State<DrawingTextBoxLayer> {
  DrawingTextBox? _draft;

  void _commitBox(DrawingTextBox updated) {
    final next = [
      for (final b in widget.boxes)
        if (b.id == updated.id) updated else b,
    ];
    setState(() => _draft = null);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.boxes.isEmpty) return const SizedBox.shrink();
    final accent = Theme.of(context).colorScheme.primary;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final raw in widget.boxes)
          _DrawingTextBoxNode(
            key: ValueKey('drawing-textbox-${raw.id}'),
            box: _draft?.id == raw.id ? _draft! : raw,
            selected: widget.selectedId == raw.id,
            accent: accent,
            onSelect: () => widget.onSelect(raw.id),
            onEdit: () => widget.onEdit(_draft?.id == raw.id ? _draft! : raw),
            onDuplicate: () =>
                widget.onDuplicate(_draft?.id == raw.id ? _draft! : raw),
            onDelete: () => widget.onDelete(raw.id),
            onPreviewChange: (draft) => setState(() => _draft = draft),
            onCommit: _commitBox,
          ),
      ],
    );
  }
}

class _DrawingTextBoxNode extends StatefulWidget {
  const _DrawingTextBoxNode({
    super.key,
    required this.box,
    required this.selected,
    required this.accent,
    required this.onSelect,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
    required this.onPreviewChange,
    required this.onCommit,
  });

  final DrawingTextBox box;
  final bool selected;
  final Color accent;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final ValueChanged<DrawingTextBox> onPreviewChange;
  final ValueChanged<DrawingTextBox> onCommit;

  @override
  State<_DrawingTextBoxNode> createState() => _DrawingTextBoxNodeState();
}

class _DrawingTextBoxNodeState extends State<_DrawingTextBoxNode> {
  DrawingTextBox? _dragStart;
  DrawingTextBox? _latestDraft;
  Offset _pointerStartGlobal = Offset.zero;

  double _visualScale() {
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return 1.0;
    final transform = renderBox.getTransformTo(null);
    final s = math.sqrt(
      transform.storage[0] * transform.storage[0] +
          transform.storage[1] * transform.storage[1],
    );
    return math.max(0.15, s);
  }

  void _startMove(DragStartDetails details) {
    _dragStart = widget.box;
    _latestDraft = null;
    _pointerStartGlobal = details.globalPosition;
    if (!widget.selected) widget.onSelect();
  }

  void _updateMove(DragUpdateDetails details) {
    final origin = _dragStart;
    if (origin == null) return;
    final delta =
        (details.globalPosition - _pointerStartGlobal) / _visualScale();
    final nextX =
        (origin.x + delta.dx).clamp(0.0, inkPage.width - 40.0).toDouble();
    final nextY =
        (origin.y + delta.dy).clamp(0.0, inkPage.height - 24.0).toDouble();
    final updated = origin.copyWith(x: nextX, y: nextY);
    _latestDraft = updated;
    widget.onPreviewChange(updated);
  }

  void _startResize(DragStartDetails details) {
    _dragStart = widget.box;
    _latestDraft = null;
    _pointerStartGlobal = details.globalPosition;
  }

  void _updateResize(DragUpdateDetails details) {
    final origin = _dragStart;
    if (origin == null) return;
    final delta =
        (details.globalPosition - _pointerStartGlobal) / _visualScale();
    final maxW = math.max(80.0, inkPage.width - origin.x);
    final nextW = (origin.width + delta.dx).clamp(80.0, maxW).toDouble();
    final updated = origin.copyWith(width: nextW);
    _latestDraft = updated;
    widget.onPreviewChange(updated);
  }

  void _endDrag() {
    if (_dragStart == null) return;
    final committed = _latestDraft ?? widget.box;
    _dragStart = null;
    _latestDraft = null;
    widget.onCommit(committed);
  }

  @override
  Widget build(BuildContext context) {
    final box = widget.box;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasBg = box.backgroundArgb != null;
    final padX = hasBg ? 10.0 : 0.0;
    final padY = hasBg ? 6.0 : 0.0;
    const handlePad = 22.0;
    const barHeight = 40.0;
    const barGap = 6.0;
    final showBelow = box.y < barHeight + barGap + 6.0;

    final body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onTap: widget.onSelect,
      onDoubleTap: widget.onEdit,
      onPanStart: _startMove,
      onPanUpdate: _updateMove,
      onPanEnd: (_) => _endDrag(),
      onPanCancel: _endDrag,
      child: Container(
        width: box.width,
        padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY),
        decoration: BoxDecoration(
          color: hasBg ? Color(box.backgroundArgb!) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: widget.selected
              ? Border.all(color: widget.accent, width: 2.2)
              : (hasBg
                  ? Border.all(
                      color: Colors.black.withValues(alpha: 0.14),
                      width: 1.0,
                    )
                  : null),
        ),
        child: Text(
          box.text,
          style: TextStyle(
            fontSize: box.fontSize,
            color: Color(box.colorArgb),
            fontWeight: box.bold ? FontWeight.w700 : FontWeight.w400,
            fontStyle: box.italic ? FontStyle.italic : FontStyle.normal,
            height: 1.25,
          ),
        ),
      ),
    );

    if (!widget.selected) {
      return Positioned(
        left: box.x,
        top: box.y,
        width: box.width,
        child: body,
      );
    }

    final toolbar = Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(18),
      color: scheme.surface.withValues(alpha: 0.96),
      child: SizedBox(
        height: barHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Editar texto',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                padding: EdgeInsets.zero,
                iconSize: 17,
                icon: const Icon(LucideIcons.pencil),
                onPressed: widget.onEdit,
              ),
              IconButton(
                tooltip: 'Diminuir fonte',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                padding: EdgeInsets.zero,
                iconSize: 17,
                icon: const Icon(LucideIcons.minus),
                onPressed: box.fontSize <= 12
                    ? null
                    : () => widget.onCommit(
                          box.copyWith(
                            fontSize: (box.fontSize - 2)
                                .clamp(12.0, 72.0)
                                .toDouble(),
                          ),
                        ),
              ),
              IconButton(
                tooltip: 'Aumentar fonte',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                padding: EdgeInsets.zero,
                iconSize: 17,
                icon: const Icon(LucideIcons.plus),
                onPressed: box.fontSize >= 72
                    ? null
                    : () => widget.onCommit(
                          box.copyWith(
                            fontSize: (box.fontSize + 2)
                                .clamp(12.0, 72.0)
                                .toDouble(),
                          ),
                        ),
              ),
              IconButton(
                tooltip: 'Negrito',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                padding: EdgeInsets.zero,
                iconSize: 17,
                isSelected: box.bold,
                icon: const Icon(LucideIcons.bold),
                onPressed: () =>
                    widget.onCommit(box.copyWith(bold: !box.bold)),
              ),
              IconButton(
                tooltip: 'Duplicar texto',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                padding: EdgeInsets.zero,
                iconSize: 17,
                icon: const Icon(LucideIcons.copy),
                onPressed: widget.onDuplicate,
              ),
              IconButton(
                tooltip: 'Excluir texto',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                padding: EdgeInsets.zero,
                iconSize: 17,
                icon: Icon(LucideIcons.trash2, color: scheme.error),
                onPressed: widget.onDelete,
              ),
            ],
          ),
        ),
      ),
    );

    final bodyWithHandle = Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: handlePad),
          child: body,
        ),
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: handlePad * 2,
          child: Center(
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                key: ValueKey('drawing-textbox-resize-${box.id}'),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onPanStart: _startResize,
                onPanUpdate: _updateResize,
                onPanEnd: (_) => _endDrag(),
                onPanCancel: _endDrag,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: Container(
                      width: 14,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: widget.accent, width: 2.2),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x33000000),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    return Positioned(
      left: box.x - handlePad,
      top: showBelow ? box.y : box.y - barHeight - barGap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: showBelow
            ? [
                bodyWithHandle,
                const SizedBox(height: barGap),
                Padding(
                  padding: const EdgeInsets.only(left: handlePad),
                  child: toolbar,
                ),
              ]
            : [
                Padding(
                  padding: const EdgeInsets.only(left: handlePad),
                  child: toolbar,
                ),
                const SizedBox(height: barGap),
                bodyWithHandle,
              ],
      ),
    );
  }
}
