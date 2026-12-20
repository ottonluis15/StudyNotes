import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../domain/ink_stroke.dart';
import '../canvas/page_ink_layer.dart';

const List<({String label, int? argb})> kTextBoxBackgroundOptions = [
  (label: 'Transparente', argb: null),
  (label: 'Claro', argb: 0xE6FFFFFF),
  (label: 'Creme', argb: 0xF2FEF9C3),
  (label: 'Escuro', argb: 0xDD1E293B),
];

/// Sentinela usado em `PopupMenuItem<int>` para representar fundo transparente
/// (`null`), pois o Flutter não dispara `onSelected` quando `value == null`.
const int _kTransparentBgSentinel = -1;

/// Camada interativa de caixas de texto dentro do `DrawingPad` (`1000 × 720`).
/// Só intercepta toques em cima de uma caixa; o restante da lousa permanece
/// 100% livre para pincéis, balde, borracha e régua.
///
/// Suporta edição **diretamente dentro da caixa** (inline), sem modal.
class DrawingTextBoxLayer extends StatefulWidget {
  const DrawingTextBoxLayer({
    super.key,
    required this.boxes,
    required this.selectedId,
    required this.editingId,
    required this.isDarkCanvas,
    required this.onSelect,
    required this.onStartEdit,
    required this.onFinishEdit,
    required this.onChanged,
    required this.onDuplicate,
    required this.onDelete,
  });

  final List<DrawingTextBox> boxes;
  final String? selectedId;
  final String? editingId;
  final bool isDarkCanvas;
  final ValueChanged<String?> onSelect;
  final ValueChanged<String> onStartEdit;
  final VoidCallback onFinishEdit;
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
            isEditing: widget.editingId == raw.id,
            isDarkCanvas: widget.isDarkCanvas,
            accent: accent,
            onSelect: () => widget.onSelect(raw.id),
            onStartEdit: () => widget.onStartEdit(raw.id),
            onFinishEdit: widget.onFinishEdit,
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
    required this.isEditing,
    required this.isDarkCanvas,
    required this.accent,
    required this.onSelect,
    required this.onStartEdit,
    required this.onFinishEdit,
    required this.onDuplicate,
    required this.onDelete,
    required this.onPreviewChange,
    required this.onCommit,
  });

  final DrawingTextBox box;
  final bool selected;
  final bool isEditing;
  final bool isDarkCanvas;
  final Color accent;
  final VoidCallback onSelect;
  final VoidCallback onStartEdit;
  final VoidCallback onFinishEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final ValueChanged<DrawingTextBox> onPreviewChange;
  final ValueChanged<DrawingTextBox> onCommit;

  @override
  State<_DrawingTextBoxNode> createState() => _DrawingTextBoxNodeState();
}

class _DrawingTextBoxNodeState extends State<_DrawingTextBoxNode> {
  late final TextEditingController _textCtrl;
  final FocusNode _focusNode = FocusNode();

  DrawingTextBox? _dragStart;
  DrawingTextBox? _latestDraft;
  Offset _pointerStartGlobal = Offset.zero;

  @override
  void initState() {
    super.initState();
    _textCtrl = TextEditingController(text: widget.box.text);
    if (widget.isEditing) {
      _scheduleFocus();
    }
  }

  @override
  void didUpdateWidget(covariant _DrawingTextBoxNode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isEditing && !oldWidget.isEditing) {
      _textCtrl.value = TextEditingValue(
        text: widget.box.text,
        selection: TextSelection.collapsed(offset: widget.box.text.length),
      );
      _scheduleFocus();
    } else if (!widget.isEditing && _textCtrl.text != widget.box.text) {
      _textCtrl.text = widget.box.text;
    } else if (widget.isEditing &&
        widget.box.text != _textCtrl.text &&
        !_focusNode.hasFocus) {
      _textCtrl.value = TextEditingValue(
        text: widget.box.text,
        selection: TextSelection.collapsed(offset: widget.box.text.length),
      );
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _textCtrl.dispose();
    super.dispose();
  }

  void _scheduleFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.isEditing) return;
      _focusNode.requestFocus();
    });
  }

  void _refocusIfEditing() {
    if (!widget.isEditing) return;
    _scheduleFocus();
  }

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
    _refocusIfEditing();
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
    final alignRight = box.x > inkPage.width - 360.0;

    final effectiveBg = hasBg
        ? Color(box.backgroundArgb!)
        : (widget.isDarkCanvas
            ? const Color(0xFF181C24)
            : const Color(0xFFFFFFFF));
    final hintColor =
        effectiveBg.computeLuminance() < 0.42 ? Colors.white54 : Colors.black38;

    final textStyle = TextStyle(
      fontSize: box.fontSize,
      color: Color(box.colorArgb),
      fontWeight: box.bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: box.italic ? FontStyle.italic : FontStyle.normal,
      height: 1.25,
    );

    final boxDecoration = BoxDecoration(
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
    );

    final Widget body;
    if (widget.isEditing) {
      body = Container(
        width: box.width,
        padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY),
        decoration: boxDecoration,
        child: TextField(
          key: ValueKey('drawing-textbox-inline-input-${box.id}'),
          controller: _textCtrl,
          focusNode: _focusNode,
          autofocus: true,
          minLines: 1,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          style: textStyle,
          cursorColor: widget.accent,
          decoration: InputDecoration(
            hintText: 'Digite o texto...',
            hintStyle: textStyle.copyWith(color: hintColor),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            isDense: true,
            contentPadding: EdgeInsets.zero,
          ),
          onChanged: (value) => widget.onCommit(box.copyWith(text: value)),
        ),
      );
    } else {
      body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTap: () {
          // Sem onDoubleTap para evitar o atraso de 300ms na arena de gestos:
          // o 1º toque seleciona instantaneamente e o 2º (toque único na caixa
          // selecionada ou duplo clique) entra direto em edição inline.
          if (!widget.selected) {
            widget.onSelect();
          } else {
            widget.onStartEdit();
          }
        },
        onPanStart: _startMove,
        onPanUpdate: _updateMove,
        onPanEnd: (_) => _endDrag(),
        onPanCancel: _endDrag,
        child: Container(
          width: box.width,
          padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY),
          decoration: boxDecoration,
          child: Text(
            box.text.isEmpty ? ' ' : box.text,
            style: textStyle,
          ),
        ),
      );
    }

    if (!widget.selected) {
      return Positioned(
        left: box.x,
        top: box.y,
        width: box.width,
        child: body,
      );
    }

    const iconConstraints = BoxConstraints(minWidth: 32, minHeight: 32);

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
              if (widget.isEditing) ...[
                Tooltip(
                  message: 'Arrastar caixa',
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onPanStart: _startMove,
                      onPanUpdate: _updateMove,
                      onPanEnd: (_) => _endDrag(),
                      onPanCancel: _endDrag,
                      child: const SizedBox(
                        width: 24,
                        height: 32,
                        child: Icon(LucideIcons.gripVertical, size: 16),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Concluir edição',
                  visualDensity: VisualDensity.compact,
                  constraints: iconConstraints,
                  padding: EdgeInsets.zero,
                  iconSize: 17,
                  color: widget.accent,
                  icon: const Icon(LucideIcons.check),
                  onPressed: widget.onFinishEdit,
                ),
              ] else
                IconButton(
                  tooltip: 'Editar texto',
                  visualDensity: VisualDensity.compact,
                  constraints: iconConstraints,
                  padding: EdgeInsets.zero,
                  iconSize: 16,
                  icon: const Icon(LucideIcons.pencil),
                  onPressed: widget.onStartEdit,
                ),
              IconButton(
                tooltip: 'Diminuir fonte',
                visualDensity: VisualDensity.compact,
                constraints: iconConstraints,
                padding: EdgeInsets.zero,
                iconSize: 16,
                icon: const Icon(LucideIcons.minus),
                onPressed: box.fontSize <= 12
                    ? null
                    : () {
                        widget.onCommit(
                          box.copyWith(
                            fontSize: (box.fontSize - 2)
                                .clamp(12.0, 72.0)
                                .toDouble(),
                          ),
                        );
                        _refocusIfEditing();
                      },
              ),
              IconButton(
                tooltip: 'Aumentar fonte',
                visualDensity: VisualDensity.compact,
                constraints: iconConstraints,
                padding: EdgeInsets.zero,
                iconSize: 16,
                icon: const Icon(LucideIcons.plus),
                onPressed: box.fontSize >= 72
                    ? null
                    : () {
                        widget.onCommit(
                          box.copyWith(
                            fontSize: (box.fontSize + 2)
                                .clamp(12.0, 72.0)
                                .toDouble(),
                          ),
                        );
                        _refocusIfEditing();
                      },
              ),
              IconButton(
                tooltip: 'Negrito',
                visualDensity: VisualDensity.compact,
                constraints: iconConstraints,
                padding: EdgeInsets.zero,
                iconSize: 16,
                isSelected: box.bold,
                icon: const Icon(LucideIcons.bold),
                onPressed: () {
                  widget.onCommit(box.copyWith(bold: !box.bold));
                  _refocusIfEditing();
                },
              ),
              IconButton(
                tooltip: 'Itálico',
                visualDensity: VisualDensity.compact,
                constraints: iconConstraints,
                padding: EdgeInsets.zero,
                iconSize: 16,
                isSelected: box.italic,
                icon: const Icon(LucideIcons.italic),
                onPressed: () {
                  widget.onCommit(box.copyWith(italic: !box.italic));
                  _refocusIfEditing();
                },
              ),
              PopupMenuButton<int>(
                tooltip: 'Cor do texto',
                padding: EdgeInsets.zero,
                constraints: iconConstraints,
                onSelected: (argb) {
                  widget.onCommit(box.copyWith(colorArgb: argb));
                  _refocusIfEditing();
                },
                onCanceled: _refocusIfEditing,
                itemBuilder: (_) => [
                  for (final entry in PageInkController.palette.entries)
                    PopupMenuItem<int>(
                      value: entry.key,
                      child: Row(
                        children: [
                          Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: Color(entry.key),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: scheme.outlineVariant,
                                width: 1.0,
                              ),
                            ),
                            child: box.colorArgb == entry.key
                                ? Icon(
                                    Icons.check,
                                    size: 12,
                                    color:
                                        Color(entry.key).computeLuminance() <
                                                0.42
                                            ? Colors.white
                                            : Colors.black87,
                                  )
                                : null,
                          ),
                          const SizedBox(width: 8),
                          Text(entry.value),
                        ],
                      ),
                    ),
                ],
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Center(
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: Color(box.colorArgb),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: scheme.outlineVariant,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              PopupMenuButton<int>(
                tooltip: 'Fundo da caixa',
                padding: EdgeInsets.zero,
                constraints: iconConstraints,
                onSelected: (raw) {
                  final nextBg = raw == _kTransparentBgSentinel ? null : raw;
                  widget.onCommit(box.copyWith(backgroundArgb: nextBg));
                  _refocusIfEditing();
                },
                onCanceled: _refocusIfEditing,
                itemBuilder: (_) => [
                  for (final option in kTextBoxBackgroundOptions)
                    PopupMenuItem<int>(
                      value: option.argb ?? _kTransparentBgSentinel,
                      child: Row(
                        children: [
                          Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: option.argb != null
                                  ? Color(option.argb!)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: box.backgroundArgb == option.argb
                                    ? scheme.primary
                                    : scheme.outlineVariant,
                                width: box.backgroundArgb == option.argb
                                    ? 2.0
                                    : 1.0,
                              ),
                            ),
                            child: option.argb == null
                                ? const Icon(LucideIcons.ban, size: 11)
                                : null,
                          ),
                          const SizedBox(width: 8),
                          Text(option.label),
                          if (box.backgroundArgb == option.argb) ...[
                            const Spacer(),
                            Icon(
                              Icons.check,
                              size: 14,
                              color: scheme.primary,
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Center(
                    child: Icon(
                      LucideIcons.paintBucket,
                      size: 16,
                      color: box.backgroundArgb != null
                          ? widget.accent
                          : scheme.onSurface,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Duplicar texto',
                visualDensity: VisualDensity.compact,
                constraints: iconConstraints,
                padding: EdgeInsets.zero,
                iconSize: 16,
                icon: const Icon(LucideIcons.copy),
                onPressed: widget.onDuplicate,
              ),
              IconButton(
                tooltip: 'Excluir texto',
                visualDensity: VisualDensity.compact,
                constraints: iconConstraints,
                padding: EdgeInsets.zero,
                iconSize: 16,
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

    final toolbarPadded = Padding(
      padding: alignRight
          ? const EdgeInsets.only(right: handlePad)
          : const EdgeInsets.only(left: handlePad),
      child: toolbar,
    );

    return Positioned(
      left: alignRight ? null : box.x - handlePad,
      right: alignRight ? inkPage.width - (box.x + box.width + handlePad) : null,
      top: showBelow ? box.y : box.y - barHeight - barGap,
      child: Column(
        crossAxisAlignment:
            alignRight ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: showBelow
            ? [
                bodyWithHandle,
                const SizedBox(height: barGap),
                toolbarPadded,
              ]
            : [
                toolbarPadded,
                const SizedBox(height: barGap),
                bodyWithHandle,
              ],
      ),
    );
  }
}
