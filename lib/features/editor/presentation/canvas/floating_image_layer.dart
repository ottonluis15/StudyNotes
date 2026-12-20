import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/note_images.dart';
import '../../domain/note_page_config.dart';

/// Camada interativa de imagens livres sobre a folha unificada (estilo
/// Photoshop / GoodNotes): arraste livre `(x, y)`, redimensionamento pelos 4
/// cantos com alvos táteis `44×44 dp`, rotação com snap de 90°, z-order e trava.
class FloatingImageLayer extends StatefulWidget {
  const FloatingImageLayer({
    super.key,
    required this.images,
    required this.items,
    required this.mode,
    required this.pageWidth,
    required this.pageHeight,
    required this.selectedId,
    required this.onSelect,
    required this.onChanged,
    this.onRequestHeight,
  });

  final NoteImages images;
  final List<FloatingImageItem> items;
  final CanvasEditorMode mode;
  final double pageWidth;
  final double pageHeight;
  final String? selectedId;
  final ValueChanged<String?> onSelect;
  final ValueChanged<List<FloatingImageItem>> onChanged;
  final ValueChanged<double>? onRequestHeight;

  @override
  State<FloatingImageLayer> createState() => _FloatingImageLayerState();
}

class _FloatingImageLayerState extends State<FloatingImageLayer> {
  final Map<String, Future<File>> _fileFutures = {};

  /// Prévia local fluida durante arraste/redimensionamento/rotação (evita gravar
  /// no banco a cada frame; só comita ao soltar).
  FloatingImageItem? _draft;

  Future<File> _fileFor(String mediaId) =>
      _fileFutures.putIfAbsent(mediaId, () => widget.images.file(mediaId));

  void _commitItem(FloatingImageItem updated) {
    final next = [
      for (final item in widget.items)
        if (item.id == updated.id) updated else item,
    ];
    setState(() => _draft = null);
    widget.onChanged(next);
    if (updated.y + updated.height + 120 > widget.pageHeight) {
      widget.onRequestHeight?.call(updated.y + updated.height + 240);
    }
  }

  void _bringToFront(FloatingImageItem target) {
    final maxZ = widget.items.fold<int>(0, (m, i) => math.max(m, i.zIndex));
    _commitItem(target.copyWith(zIndex: maxZ + 1));
  }

  void _sendToBack(FloatingImageItem target) {
    final minZ = widget.items.fold<int>(0, (m, i) => math.min(m, i.zIndex));
    _commitItem(target.copyWith(zIndex: minZ - 1));
  }

  void _deleteItem(String id) {
    widget.onSelect(null);
    widget.onChanged(widget.items.where((i) => i.id != id).toList());
  }

  Future<void> _editCaption(FloatingImageItem item) async {
    var captionText = item.caption;
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Legenda da imagem'),
        content: TextFormField(
          initialValue: captionText,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Descreva o diagrama, esquema ou foto...',
          ),
          onChanged: (v) => captionText = v,
          onFieldSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(captionText.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (saved != null) {
      _commitItem(item.copyWith(caption: saved));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();

    final sorted = [...widget.items]
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    final interactive = widget.mode != CanvasEditorMode.draw;

    return IgnorePointer(
      ignoring: !interactive,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final raw in sorted)
            _buildItem(
              context,
              _draft?.id == raw.id ? _draft! : raw,
            ),
        ],
      ),
    );
  }

  static const double _handlePad = 48.0;
  static const double _topBarReserve = 42.0;

  Widget _buildItem(BuildContext context, FloatingImageItem item) {
    final selected = widget.selectedId == item.id;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;

    return Positioned(
      left: item.x - _handlePad,
      top: item.y - _handlePad - _topBarReserve,
      width: item.width + _handlePad * 2,
      // Margem interna `_handlePad` + `_topBarReserve` mantém as 4 alças de
      // canto, a alça de rotação (mesmo a 180°) e a barra superior 100% dentro
      // do hit-test sem deslocar a imagem ao selecionar.
      child: _FloatingImageNode(
        key: ValueKey('floating-img-${item.id}'),
        item: item,
        handlePad: _handlePad,
        topBarReserve: _topBarReserve,
        fileFuture: _fileFor(item.mediaId),
        selected: selected,
        accent: accent,
        pageWidth: widget.pageWidth,
        pageHeight: widget.pageHeight,
        onTap: () => widget.onSelect(selected ? null : item.id),
        onPreviewChange: (next) {
          if (widget.selectedId != item.id) widget.onSelect(item.id);
          setState(() => _draft = next);
        },
        onCommit: _commitItem,
        onToggleLock: () => _commitItem(item.copyWith(locked: !item.locked)),
        onRotate90: () => _commitItem(
          item.copyWith(rotation: item.rotation + math.pi / 2),
        ),
        onBringFront: () => _bringToFront(item),
        onSendBack: () => _sendToBack(item),
        onEditCaption: () => unawaited(_editCaption(item)),
        onDelete: () => _deleteItem(item.id),
      ),
    );
  }
}

class _FloatingImageNode extends StatefulWidget {
  const _FloatingImageNode({
    super.key,
    required this.item,
    required this.handlePad,
    required this.topBarReserve,
    required this.fileFuture,
    required this.selected,
    required this.accent,
    required this.pageWidth,
    required this.pageHeight,
    required this.onTap,
    required this.onPreviewChange,
    required this.onCommit,
    required this.onToggleLock,
    required this.onRotate90,
    required this.onBringFront,
    required this.onSendBack,
    required this.onEditCaption,
    required this.onDelete,
  });

  final FloatingImageItem item;
  final double handlePad;
  final double topBarReserve;
  final Future<File> fileFuture;
  final bool selected;
  final Color accent;
  final double pageWidth;
  final double pageHeight;
  final VoidCallback onTap;
  final ValueChanged<FloatingImageItem> onPreviewChange;
  final ValueChanged<FloatingImageItem> onCommit;
  final VoidCallback onToggleLock;
  final VoidCallback onRotate90;
  final VoidCallback onBringFront;
  final VoidCallback onSendBack;
  final VoidCallback onEditCaption;
  final VoidCallback onDelete;

  @override
  State<_FloatingImageNode> createState() => _FloatingImageNodeState();
}

class _FloatingImageNodeState extends State<_FloatingImageNode> {
  final GlobalKey _imageBoxKey = GlobalKey();
  FloatingImageItem? _dragStart;
  FloatingImageItem? _latestDraft;
  Offset _pointerStartGlobal = Offset.zero;
  Offset _rotateCenterGlobal = Offset.zero;
  double _startAngle = 0;
  bool _rotating = false;

  double _currentVisualScale() {
    final box = _imageBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || box.size.width <= 0) return 1.0;
    final scale = (box.localToGlobal(Offset(box.size.width, 0)) -
            box.localToGlobal(Offset.zero))
        .distance /
        box.size.width;
    return scale <= 0.05 ? 1.0 : scale;
  }

  void _startMove(DragStartDetails details) {
    if (widget.item.locked) return;
    _dragStart = widget.item;
    _latestDraft = null;
    _pointerStartGlobal = details.globalPosition;
    _rotating = false;
  }

  void _updateMove(DragUpdateDetails details) {
    final origin = _dragStart;
    if (origin == null || origin.locked) return;
    final safeScale = _currentVisualScale();
    final delta = (details.globalPosition - _pointerStartGlobal) / safeScale;
    final nextX = (origin.x + delta.dx)
        .clamp(0.0, math.max(0.0, widget.pageWidth - 48))
        .toDouble();
    final nextY = (origin.y + delta.dy).clamp(0.0, 23000.0).toDouble();
    final updated = origin.copyWith(x: nextX, y: nextY);
    _latestDraft = updated;
    widget.onPreviewChange(updated);
  }

  void _endDrag() {
    if (_dragStart == null) return;
    final committed = _latestDraft ?? widget.item;
    _dragStart = null;
    _latestDraft = null;
    if (_rotating) {
      setState(() => _rotating = false);
    }
    widget.onCommit(committed);
  }

  void _startResize(DragStartDetails details) {
    if (widget.item.locked) return;
    _dragStart = widget.item;
    _latestDraft = null;
    _pointerStartGlobal = details.globalPosition;
    _rotating = false;
  }

  void _updateResize(
    DragUpdateDetails details, {
    required bool left,
    required bool top,
  }) {
    final origin = _dragStart;
    if (origin == null || origin.locked) return;
    final safeScale = _currentVisualScale();
    final rawDelta = (details.globalPosition - _pointerStartGlobal) / safeScale;
    // Desrotaciona o delta para o eixo local da imagem.
    final cosA = math.cos(-origin.rotation);
    final sinA = math.sin(-origin.rotation);
    final dx = rawDelta.dx * cosA - rawDelta.dy * sinA;
    final dy = rawDelta.dx * sinA + rawDelta.dy * cosA;

    final aspect = origin.width / math.max(1.0, origin.height);
    final widthChange = left ? -dx : dx;
    final heightChange = top ? -dy : dy;
    // Usa o eixo com maior intenção de movimento preservando a proporção.
    final deltaW = widthChange.abs() >= heightChange.abs() * aspect
        ? widthChange
        : heightChange * aspect;

    final nextW = (origin.width + deltaW).clamp(56.0, widget.pageWidth - 16);
    final nextH = (nextW / aspect).clamp(56.0, 1400.0);
    final nextX = left
        ? (origin.x + (origin.width - nextW))
            .clamp(0.0, widget.pageWidth - 48)
        : origin.x;
    final nextY = top
        ? (origin.y + (origin.height - nextH)).clamp(0.0, 23000.0)
        : origin.y;

    final updated = origin.copyWith(
      x: nextX,
      y: nextY,
      width: nextW,
      height: nextH,
    );
    _latestDraft = updated;
    widget.onPreviewChange(updated);
  }

  void _startRotate(DragStartDetails details) {
    if (widget.item.locked) return;
    final box = _imageBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final center = box.localToGlobal(
      Offset(box.size.width / 2, box.size.height / 2),
    );
    _dragStart = widget.item;
    _latestDraft = null;
    _rotateCenterGlobal = center;
    _startAngle = math.atan2(
      details.globalPosition.dy - center.dy,
      details.globalPosition.dx - center.dx,
    );
    setState(() => _rotating = true);
  }

  void _updateRotate(DragUpdateDetails details) {
    final origin = _dragStart;
    if (origin == null || origin.locked) return;
    final current = math.atan2(
      details.globalPosition.dy - _rotateCenterGlobal.dy,
      details.globalPosition.dx - _rotateCenterGlobal.dx,
    );
    var delta = current - _startAngle;
    while (delta > math.pi) {
      delta -= 2 * math.pi;
    }
    while (delta < -math.pi) {
      delta += 2 * math.pi;
    }
    var nextRot = origin.rotation + delta;
    // Snap magnético suave em múltiplos de 90° (dentro de 5°).
    const step = math.pi / 2;
    final nearest = (nextRot / step).round() * step;
    if ((nextRot - nearest).abs() < 5 * math.pi / 180) {
      nextRot = nearest;
    }
    final updated = origin.copyWith(rotation: nextRot);
    _latestDraft = updated;
    widget.onPreviewChange(updated);
  }

  int _normalizedDegrees(double radians) {
    final deg = (radians * 180 / math.pi).round() % 360;
    return deg < 0 ? deg + 360 : deg;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final pad = widget.handlePad;
    final theme = Theme.of(context);
    final outerW = item.width + pad * 2;
    final outerH = item.height + pad * 2;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Espaço fixo acima da área rotacionada: impede salto ao selecionar e
        // evita colisão entre a barra superior e a alça de rotação a 180°.
        SizedBox(
          height: widget.topBarReserve,
          child: widget.selected
              ? Align(
                  alignment: Alignment.bottomCenter,
                  child: Material(
                    elevation: 4,
                    borderRadius: BorderRadius.circular(20),
                    color: theme.colorScheme.surface,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Wrap(
                        spacing: 0,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _MiniAction(
                            tooltip: item.locked
                                ? 'Destravar imagem'
                                : 'Travar posição',
                            icon: item.locked
                                ? LucideIcons.lock
                                : LucideIcons.lockOpen,
                            active: item.locked,
                            onPressed: widget.onToggleLock,
                          ),
                          if (!item.locked)
                            _MiniAction(
                              tooltip: 'Girar 90°',
                              icon: LucideIcons.rotateCw,
                              onPressed: widget.onRotate90,
                            ),
                          _MiniAction(
                            tooltip: 'Editar legenda',
                            icon: LucideIcons.captions,
                            onPressed: widget.onEditCaption,
                          ),
                          _MiniAction(
                            tooltip: 'Trazer para frente',
                            icon: LucideIcons.bringToFront,
                            onPressed: widget.onBringFront,
                          ),
                          _MiniAction(
                            tooltip: 'Enviar para trás',
                            icon: LucideIcons.sendToBack,
                            onPressed: widget.onSendBack,
                          ),
                          _MiniAction(
                            tooltip: 'Remover imagem',
                            icon: LucideIcons.trash2,
                            color: theme.colorScheme.error,
                            onPressed: widget.onDelete,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : const IgnorePointer(child: SizedBox.shrink()),
        ),
        SizedBox(
          width: outerW,
          height: outerH,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Imagem + 4 alças de redimensionamento + alça de rotação dentro
              // da área rotacionada (todas 100% dentro do box de hit-test).
              Positioned.fill(
                child: Transform.rotate(
                  angle: item.rotation,
                  alignment: Alignment.center,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: pad,
                        top: pad,
                        width: item.width,
                        height: item.height,
                        child: GestureDetector(
                          key: _imageBoxKey,
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onTap,
                          onPanStart: _startMove,
                          onPanUpdate: _updateMove,
                          onPanEnd: (_) => _endDrag(),
                          onPanCancel: _endDrag,
                          child: MouseRegion(
                            cursor: item.locked
                                ? SystemMouseCursors.basic
                                : SystemMouseCursors.move,
                            child: Opacity(
                              opacity: item.opacity,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  border: widget.selected
                                      ? Border.all(
                                          color: widget.accent,
                                          width: 2,
                                        )
                                      : null,
                                  boxShadow: widget.selected
                                      ? [
                                          BoxShadow(
                                            color: widget.accent
                                                .withValues(alpha: 0.22),
                                            blurRadius: 10,
                                          ),
                                        ]
                                      : null,
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(5),
                                  child: FutureBuilder<File>(
                                    future: widget.fileFuture,
                                    builder: (_, snap) {
                                      if (snap.hasError) {
                                        return ColoredBox(
                                          color: theme.colorScheme
                                              .surfaceContainerHighest,
                                          child: const Center(
                                            child: Icon(
                                              Icons.broken_image_outlined,
                                            ),
                                          ),
                                        );
                                      }
                                      if (!snap.hasData) {
                                        return const Center(
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        );
                                      }
                                      return Image.file(
                                        snap.data!,
                                        fit: BoxFit.fill,
                                        cacheWidth: 1280,
                                        semanticLabel: item.name,
                                        errorBuilder: (_, __, ___) =>
                                            const Center(
                                          child: Icon(
                                            Icons.broken_image_outlined,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.selected && !item.locked) ...[
                        // Haste visual ligando a base da imagem à alça de rotação.
                        Positioned(
                          bottom: pad - 24,
                          left: pad + (item.width / 2) - 1,
                          width: 2,
                          height: 24,
                          child: IgnorePointer(
                            child: ColoredBox(
                              color: widget.accent.withValues(alpha: 0.7),
                            ),
                          ),
                        ),
                        // 4 alças de redimensionamento com alvo tátil 44×44.
                        _CornerHandle(
                          left: pad - 22,
                          top: pad - 22,
                          cursor: SystemMouseCursors.resizeUpLeftDownRight,
                          accent: widget.accent,
                          onPanStart: _startResize,
                          onPanUpdate: (d) =>
                              _updateResize(d, left: true, top: true),
                          onPanEnd: (_) => _endDrag(),
                          onPanCancel: _endDrag,
                        ),
                        _CornerHandle(
                          right: pad - 22,
                          top: pad - 22,
                          cursor: SystemMouseCursors.resizeUpRightDownLeft,
                          accent: widget.accent,
                          onPanStart: _startResize,
                          onPanUpdate: (d) =>
                              _updateResize(d, left: false, top: true),
                          onPanEnd: (_) => _endDrag(),
                          onPanCancel: _endDrag,
                        ),
                        _CornerHandle(
                          left: pad - 22,
                          bottom: pad - 22,
                          cursor: SystemMouseCursors.resizeUpRightDownLeft,
                          accent: widget.accent,
                          onPanStart: _startResize,
                          onPanUpdate: (d) =>
                              _updateResize(d, left: true, top: false),
                          onPanEnd: (_) => _endDrag(),
                          onPanCancel: _endDrag,
                        ),
                        _CornerHandle(
                          right: pad - 22,
                          bottom: pad - 22,
                          cursor: SystemMouseCursors.resizeUpLeftDownRight,
                          accent: widget.accent,
                          onPanStart: _startResize,
                          onPanUpdate: (d) =>
                              _updateResize(d, left: false, top: false),
                          onPanEnd: (_) => _endDrag(),
                          onPanCancel: _endDrag,
                        ),
                        // Alça de rotação inferior central (100% dentro do box!).
                        Positioned(
                          bottom: pad - 46,
                          left: pad + (item.width / 2) - 22,
                          child: Tooltip(
                            message: 'Arraste para girar (snap a cada 90°)',
                            child: MouseRegion(
                              cursor: _rotating
                                  ? SystemMouseCursors.grabbing
                                  : SystemMouseCursors.grab,
                              child: GestureDetector(
                                key: ValueKey('floating-img-rotate-${item.id}'),
                                behavior: HitTestBehavior.opaque,
                                onPanStart: _startRotate,
                                onPanUpdate: _updateRotate,
                                onPanEnd: (_) => _endDrag(),
                                onPanCancel: _endDrag,
                                child: SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: Center(
                                    child: Container(
                                      width: 26,
                                      height: 26,
                                      decoration: BoxDecoration(
                                        color: _rotating
                                            ? widget.accent
                                            : Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: widget.accent,
                                          width: 2,
                                        ),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Color(0x33000000),
                                            blurRadius: 4,
                                          ),
                                        ],
                                      ),
                                      child: Icon(
                                        Icons.rotate_right,
                                        size: 15,
                                        color: _rotating
                                            ? Colors.white
                                            : widget.accent,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // Indicador flutuante de ângulo durante a rotação.
              if (_rotating)
                Positioned(
                  top: pad + 8,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${_normalizedDegrees(item.rotation)}°',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (item.caption.isNotEmpty)
          Transform.translate(
            offset: Offset(0, -(pad - 6)),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: pad),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  item.caption,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontStyle: FontStyle.italic,
                    fontSize: 11.5,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _CornerHandle extends StatelessWidget {
  const _CornerHandle({
    this.left,
    this.right,
    this.top,
    this.bottom,
    required this.cursor,
    required this.accent,
    required this.onPanStart,
    required this.onPanUpdate,
    required this.onPanEnd,
    this.onPanCancel,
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
  final GestureDragCancelCallback? onPanCancel;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      child: MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: onPanStart,
          onPanUpdate: onPanUpdate,
          onPanEnd: onPanEnd,
          onPanCancel: onPanCancel,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: accent, width: 2.2),
                  boxShadow: const [
                    BoxShadow(color: Color(0x33000000), blurRadius: 3),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.active = false,
    this.color,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
      padding: EdgeInsets.zero,
      icon: Icon(
        icon,
        size: 16,
        color: color ?? (active ? scheme.primary : scheme.onSurface),
      ),
      onPressed: onPressed,
    );
  }
}
