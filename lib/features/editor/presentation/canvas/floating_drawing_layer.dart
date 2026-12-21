import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../domain/note_page_config.dart';
import '../drawing/drawing_pad.dart';

/// Camada de caixas de desenho livres sobre a folha unificada.
/// Mantém os desenhos fora do fluxo de texto para nunca desalinhar linhas
/// pautadas, oferecendo visual enxuto (só o desenho + barra superior fina),
/// movimentação livre e redimensionamento pelos 4 cantos.
class FloatingDrawingLayer extends StatefulWidget {
  const FloatingDrawingLayer({
    super.key,
    required this.items,
    required this.mode,
    required this.pageWidth,
    required this.pageHeight,
    required this.selectedId,
    required this.isCompact,
    required this.onSelect,
    required this.onChanged,
    this.sheetIsDark = false,
    this.originOffset = Offset.zero,
    this.minX = -4000.0,
    this.maxX = 6000.0,
    this.minY = -4000.0,
    this.maxY = 24000.0,
    this.onRequestHeight,
    this.autoOpenId,
    this.onAutoOpened,
  });

  final List<FloatingDrawingItem> items;
  final CanvasEditorMode mode;
  final double pageWidth;
  final double pageHeight;
  final String? selectedId;
  final bool isCompact;
  final bool sheetIsDark;
  final ValueChanged<String?> onSelect;
  final ValueChanged<List<FloatingDrawingItem>> onChanged;
  final Offset originOffset;
  final double minX;
  final double maxX;
  final double minY;
  final double maxY;
  final ValueChanged<double>? onRequestHeight;
  final String? autoOpenId;
  final VoidCallback? onAutoOpened;

  @override
  State<FloatingDrawingLayer> createState() => _FloatingDrawingLayerState();
}

class _FloatingDrawingLayerState extends State<FloatingDrawingLayer> {
  FloatingDrawingItem? _draft;
  String? _lastAutoOpenedId;
  bool _editorOpen = false;

  @override
  void initState() {
    super.initState();
    _checkAutoOpen();
  }

  @override
  void didUpdateWidget(covariant FloatingDrawingLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.autoOpenId != oldWidget.autoOpenId) {
      _checkAutoOpen();
    }
  }

  void _checkAutoOpen() {
    final targetId = widget.autoOpenId;
    if (targetId == null || targetId == _lastAutoOpenedId) return;
    final target = widget.items.where((i) => i.id == targetId).firstOrNull;
    if (target == null) return;
    _lastAutoOpenedId = targetId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onAutoOpened?.call();
      unawaited(_openPad(target));
    });
  }

  void _commitItem(FloatingDrawingItem updated) {
    final next = [
      for (final item in widget.items)
        if (item.id == updated.id) updated else item,
    ];
    setState(() => _draft = null);
    widget.onChanged(next);
    final overlapsPageX =
        updated.x + updated.width > 0 && updated.x < widget.pageWidth;
    if (overlapsPageX && updated.y + updated.height + 120 > widget.pageHeight) {
      widget.onRequestHeight?.call(updated.y + updated.height + 240);
    }
  }

  void _deleteItem(String id) {
    widget.onSelect(null);
    widget.onChanged(widget.items.where((i) => i.id != id).toList());
  }

  Future<void> _openPad(FloatingDrawingItem item) async {
    if (_editorOpen) return;
    _editorOpen = true;
    var latestStrokes = item.strokes;
    var latestPaper = item.paper;
    var latestBgColor = item.backgroundColorArgb;
    var latestHasShadow = item.hasShadow;
    var latestHasBorder = item.hasBorder;
    var latestBorderColor = item.borderColorArgb;
    var latestBorderWidth = item.borderWidth;
    var latestTextBoxes = item.textBoxes;

    void pushUpdate() {
      final current =
          widget.items.where((i) => i.id == item.id).firstOrNull ?? item;
      _commitItem(
        current.copyWith(
          strokes: latestStrokes,
          paper: latestPaper,
          backgroundColorArgb: latestBgColor,
          hasShadow: latestHasShadow,
          hasBorder: latestHasBorder,
          borderColorArgb: latestBorderColor,
          borderWidth: latestBorderWidth,
          textBoxes: latestTextBoxes,
        ),
      );
    }

    try {
      FocusManager.instance.primaryFocus?.unfocus();
      await showDialog<void>(
        context: context,
        useSafeArea: false,
        builder: (_) => DrawingPad(
          initial: latestStrokes,
          initialPaper: latestPaper,
          initialBackgroundColorArgb: latestBgColor,
          initialHasShadow: latestHasShadow,
          initialHasBorder: latestHasBorder,
          initialBorderColorArgb: latestBorderColor,
          initialBorderWidth: latestBorderWidth,
          sheetIsDark: widget.sheetIsDark,
          initialTextBoxes: latestTextBoxes,
          initialDrawWithFinger:
              widget.isCompact || Platform.isAndroid || Platform.isIOS,
          onChanged: (next) {
            latestStrokes = List.unmodifiable(next);
            pushUpdate();
          },
          onPaperChanged: (paper) {
            latestPaper = paper;
            pushUpdate();
          },
          onBackgroundColorChanged: (argb) {
            latestBgColor = argb;
            pushUpdate();
          },
          onHasShadowChanged: (v) {
            latestHasShadow = v;
            pushUpdate();
          },
          onHasBorderChanged: (v) {
            latestHasBorder = v;
            pushUpdate();
          },
          onBorderColorChanged: (argb) {
            latestBorderColor = argb;
            pushUpdate();
          },
          onBorderWidthChanged: (w) {
            latestBorderWidth = w;
            pushUpdate();
          },
          onTextBoxesChanged: (next) {
            latestTextBoxes = List.unmodifiable(next);
            pushUpdate();
          },
        ),
      );
    } finally {
      _editorOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();

    final sorted = [...widget.items]
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    final interactive = widget.mode != CanvasEditorMode.draw;
    final accent = Theme.of(context).colorScheme.primary;

    return IgnorePointer(
      ignoring: !interactive,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final raw in sorted)
            _buildItem(
              _draft?.id == raw.id ? _draft! : raw,
              accent,
            ),
        ],
      ),
    );
  }

  static const double _handlePad = 24.0;
  static const double _topBarHeight = 36.0;
  static const double _topBarGap = 6.0;

  Widget _buildItem(FloatingDrawingItem item, Color accent) {
    final selected = widget.selectedId == item.id;

    return Positioned(
      left: widget.originOffset.dx + item.x - _handlePad,
      top: widget.originOffset.dy +
          item.y -
          _topBarHeight -
          _topBarGap -
          _handlePad,
      width: item.width + _handlePad * 2,
      child: _FloatingDrawingNode(
        key: ValueKey('floating-drw-${item.id}'),
        item: item,
        handlePad: _handlePad,
        topBarHeight: _topBarHeight,
        topBarGap: _topBarGap,
        selected: selected,
        isCompact: widget.isCompact,
        sheetIsDark: widget.sheetIsDark,
        accent: accent,
        mode: widget.mode,
        pageWidth: widget.pageWidth,
        minX: widget.minX,
        maxX: widget.maxX,
        minY: widget.minY,
        maxY: widget.maxY,
        onTapSelect: () => widget.onSelect(selected ? null : item.id),
        onEdit: () => unawaited(_openPad(item)),
        onToggleLock: () => _commitItem(item.copyWith(locked: !item.locked)),
        onDelete: () => _deleteItem(item.id),
        onPreviewChange: (draft) => setState(() => _draft = draft),
        onCommit: _commitItem,
      ),
    );
  }
}

class _FloatingDrawingNode extends StatefulWidget {
  const _FloatingDrawingNode({
    super.key,
    required this.item,
    required this.handlePad,
    required this.topBarHeight,
    required this.topBarGap,
    required this.selected,
    required this.isCompact,
    required this.sheetIsDark,
    required this.accent,
    required this.mode,
    required this.pageWidth,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.onTapSelect,
    required this.onEdit,
    required this.onToggleLock,
    required this.onDelete,
    required this.onPreviewChange,
    required this.onCommit,
  });

  final FloatingDrawingItem item;
  final double handlePad;
  final double topBarHeight;
  final double topBarGap;
  final bool selected;
  final bool isCompact;
  final bool sheetIsDark;
  final Color accent;
  final CanvasEditorMode mode;
  final double pageWidth;
  final double minX;
  final double maxX;
  final double minY;
  final double maxY;
  final VoidCallback onTapSelect;
  final VoidCallback onEdit;
  final VoidCallback onToggleLock;
  final VoidCallback onDelete;
  final ValueChanged<FloatingDrawingItem> onPreviewChange;
  final ValueChanged<FloatingDrawingItem> onCommit;

  @override
  State<_FloatingDrawingNode> createState() => _FloatingDrawingNodeState();
}

class _FloatingDrawingNodeState extends State<_FloatingDrawingNode> {
  FloatingDrawingItem? _dragStart;
  FloatingDrawingItem? _latestDraft;
  Offset _pointerStartGlobal = Offset.zero;
  bool _hovered = false;

  double _currentVisualScale() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.width == 0) return 1.0;
    final transform = box.getTransformTo(null);
    final s = math.sqrt(
      transform.storage[0] * transform.storage[0] +
          transform.storage[1] * transform.storage[1],
    );
    return math.max(0.2, s);
  }

  void _startMove(DragStartDetails details) {
    if (widget.item.locked) return;
    _dragStart = widget.item;
    _latestDraft = null;
    _pointerStartGlobal = details.globalPosition;
    if (!widget.selected) widget.onTapSelect();
  }

  void _updateMove(DragUpdateDetails details) {
    final origin = _dragStart;
    if (origin == null || origin.locked) return;
    final safeScale = _currentVisualScale();
    final delta = (details.globalPosition - _pointerStartGlobal) / safeScale;
    final nextX =
        (origin.x + delta.dx).clamp(widget.minX, widget.maxX).toDouble();
    final nextY =
        (origin.y + delta.dy).clamp(widget.minY, widget.maxY).toDouble();
    final updated = origin.copyWith(x: nextX, y: nextY);
    _latestDraft = updated;
    widget.onPreviewChange(updated);
  }

  void _startResize(DragStartDetails details) {
    if (widget.item.locked) return;
    _dragStart = widget.item;
    _latestDraft = null;
    _pointerStartGlobal = details.globalPosition;
  }

  void _updateResize(
    DragUpdateDetails details, {
    required bool left,
    required bool top,
  }) {
    final origin = _dragStart;
    if (origin == null || origin.locked) return;
    final safeScale = _currentVisualScale();
    final delta = (details.globalPosition - _pointerStartGlobal) / safeScale;
    final dx = left ? -delta.dx : delta.dx;
    final dy = top ? -delta.dy : delta.dy;
    final maxW = math.max(160.0, widget.pageWidth * 2.0);
    final nextW = (origin.width + dx).clamp(160.0, maxW).toDouble();
    final nextH = (origin.height + dy).clamp(120.0, 1600.0).toDouble();
    final nextX = left
        ? (origin.x + (origin.width - nextW))
            .clamp(widget.minX, widget.maxX)
            .toDouble()
        : origin.x;
    final nextY = top
        ? (origin.y + (origin.height - nextH))
            .clamp(widget.minY, widget.maxY)
            .toDouble()
        : origin.y;
    final updated =
        origin.copyWith(x: nextX, y: nextY, width: nextW, height: nextH);
    _latestDraft = updated;
    widget.onPreviewChange(updated);
  }

  void _endDrag() {
    if (_dragStart == null) return;
    final committed = _latestDraft ?? widget.item;
    _dragStart = null;
    _latestDraft = null;
    widget.onCommit(committed);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final pad = widget.handlePad;
    final topOffset = pad + widget.topBarHeight + widget.topBarGap;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final showTopBar = widget.isCompact
        ? widget.mode == CanvasEditorMode.objects
        : (_hovered || widget.selected || _dragStart != null);

    final BoxBorder? boxBorder = widget.selected
        ? Border.all(color: widget.accent, width: 2.0)
        : (item.hasBorder
            ? Border.all(
                color: Color(item.borderColorArgb),
                width: item.borderWidth,
              )
            : null);

    final List<BoxShadow>? boxShadows = item.hasShadow
        ? [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.22),
              blurRadius: 16,
              spreadRadius: 1,
              offset: const Offset(0, 6),
            ),
          ]
        : null;

    return MouseRegion(
      onEnter: (_) {
        if (!_hovered && mounted) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered && mounted) setState(() => _hovered = false);
      },
      child: SizedBox(
        width: item.width + pad * 2,
        height: topOffset + item.height + pad,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Barra superior flutuante: no Desktop só aparece no hover/seleção;
            // no Mobile só aparece no modo Mover (CanvasEditorMode.objects).
            Positioned(
              left: pad,
              top: pad,
              width: item.width,
              height: widget.topBarHeight,
              child: IgnorePointer(
                ignoring: !showTopBar,
                child: AnimatedOpacity(
                  key: ValueKey('floating-drw-bar-opacity-${item.id}'),
                  opacity: showTopBar ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 140),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Material(
                      elevation: 3,
                      borderRadius: BorderRadius.circular(18),
                      color: scheme.surface.withValues(alpha: 0.96),
                      child: GestureDetector(
                        key: ValueKey('floating-drw-handle-${item.id}'),
                        behavior: HitTestBehavior.opaque,
                        dragStartBehavior: DragStartBehavior.down,
                        onTap: widget.onTapSelect,
                        onPanStart: _startMove,
                        onPanUpdate: _updateMove,
                        onPanEnd: (_) => _endDrag(),
                        onPanCancel: _endDrag,
                        child: Container(
                          height: widget.topBarHeight,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: scheme.outlineVariant
                                  .withValues(alpha: 0.55),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                LucideIcons.gripHorizontal,
                                size: 14,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              InkWell(
                                key: ValueKey('floating-drw-edit-${item.id}'),
                                borderRadius: BorderRadius.circular(6),
                                onTap: widget.onEdit,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 3,
                                  ),
                                  child: Text(
                                    item.strokes.isEmpty &&
                                            item.textBoxes.isEmpty
                                        ? 'Desenhar'
                                        : 'Editar',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: item.locked
                                    ? 'Destravar desenho'
                                    : 'Travar desenho',
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                padding: EdgeInsets.zero,
                                iconSize: 13,
                                icon: Icon(
                                  item.locked
                                      ? LucideIcons.lock
                                      : LucideIcons.unlock,
                                  color: item.locked
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                onPressed: widget.onToggleLock,
                              ),
                              IconButton(
                                tooltip: 'Excluir desenho',
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                padding: EdgeInsets.zero,
                                iconSize: 13,
                                icon: Icon(
                                  LucideIcons.trash2,
                                  color: scheme.error,
                                ),
                                onPressed: widget.onDelete,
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
            // Área limpa exibindo só o desenho (com transparência, borda e sombra reais)
            Positioned(
              left: pad,
              top: topOffset,
              width: item.width,
              height: item.height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: boxBorder,
                  boxShadow: boxShadows,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    item.hasBorder || widget.selected ? 9 : 10,
                  ),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onTap: () {
                      if (widget.mode == CanvasEditorMode.text) {
                        widget.onEdit();
                      } else {
                        widget.onTapSelect();
                      }
                    },
                    onDoubleTap: widget.mode == CanvasEditorMode.text
                        ? null
                        : widget.onEdit,
                    onPanStart: widget.mode == CanvasEditorMode.objects
                        ? _startMove
                        : null,
                    onPanUpdate: widget.mode == CanvasEditorMode.objects
                        ? _updateMove
                        : null,
                    onPanEnd: widget.mode == CanvasEditorMode.objects
                        ? (_) => _endDrag()
                        : null,
                    onPanCancel: widget.mode == CanvasEditorMode.objects
                        ? _endDrag
                        : null,
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: InkPagePainter(
                        item.strokes,
                        paper: item.paper,
                        backgroundColorArgb: item.backgroundColorArgb,
                        fallbackIsDark: widget.sheetIsDark,
                        textBoxes: item.textBoxes,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 4 alças de canto com alvo tátil 44×44 dp para redimensionamento livre
            if (widget.selected && !item.locked) ...[
              _ResizeCorner(
                key: ValueKey('floating-drw-resize-tl-${item.id}'),
                left: pad - 22,
                top: topOffset - 22,
                cursor: SystemMouseCursors.resizeUpLeftDownRight,
                accent: widget.accent,
                onPanStart: _startResize,
                onPanUpdate: (d) => _updateResize(d, left: true, top: true),
                onPanEnd: (_) => _endDrag(),
                onPanCancel: _endDrag,
              ),
              _ResizeCorner(
                key: ValueKey('floating-drw-resize-tr-${item.id}'),
                right: pad - 22,
                top: topOffset - 22,
                cursor: SystemMouseCursors.resizeUpRightDownLeft,
                accent: widget.accent,
                onPanStart: _startResize,
                onPanUpdate: (d) => _updateResize(d, left: false, top: true),
                onPanEnd: (_) => _endDrag(),
                onPanCancel: _endDrag,
              ),
              _ResizeCorner(
                key: ValueKey('floating-drw-resize-bl-${item.id}'),
                left: pad - 22,
                bottom: pad - 22,
                cursor: SystemMouseCursors.resizeUpRightDownLeft,
                accent: widget.accent,
                onPanStart: _startResize,
                onPanUpdate: (d) => _updateResize(d, left: true, top: false),
                onPanEnd: (_) => _endDrag(),
                onPanCancel: _endDrag,
              ),
              _ResizeCorner(
                key: ValueKey('floating-drw-resize-br-${item.id}'),
                right: pad - 22,
                bottom: pad - 22,
                cursor: SystemMouseCursors.resizeUpLeftDownRight,
                accent: widget.accent,
                onPanStart: _startResize,
                onPanUpdate: (d) => _updateResize(d, left: false, top: false),
                onPanEnd: (_) => _endDrag(),
                onPanCancel: _endDrag,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ResizeCorner extends StatelessWidget {
  const _ResizeCorner({
    super.key,
    this.left,
    this.right,
    this.top,
    this.bottom,
    required this.cursor,
    required this.accent,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
    required this.onPanCancel,
  });

  final double? left;
  final double? right;
  final double? top;
  final double? bottom;
  final MouseCursor cursor;
  final Color accent;
  final GestureDragStartCallback onPanStart;
  final GestureDragUpdateCallback onPanUpdate;
  final GestureDragEndCallback onPanEnd;
  final GestureDragCancelCallback onPanCancel;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      width: 44,
      height: 44,
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: onPanStart,
          onPanUpdate: onPanUpdate,
          onPanEnd: onPanEnd,
          onPanCancel: onPanCancel,
          child: Center(
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: accent, width: 2.2),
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
    );
  }
}
