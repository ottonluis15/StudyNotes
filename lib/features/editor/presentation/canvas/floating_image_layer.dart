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
    final ctrl = TextEditingController(text: item.caption);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Legenda da imagem'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Descreva o diagrama, esquema ou foto...',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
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

  Widget _buildItem(BuildContext context, FloatingImageItem item) {
    final selected = widget.selectedId == item.id;
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;

    return Positioned(
      left: item.x,
      top: item.y,
      width: item.width,
      // Espaço extra vertical reservado para legenda opcional sem cortar.
      child: _FloatingImageNode(
        key: ValueKey('floating-img-${item.id}'),
        item: item,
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
    required this.fileFuture,
    required this.selected,
    required this.accent,
    required this.pageWidth,
    required this.pageHeight,
    required this.onTap,
    required this.onPreviewChange,
    required this.onCommit,
    required this.onToggleLock,
    required this.onBringFront,
    required this.onSendBack,
    required this.onEditCaption,
    required this.onDelete,
  });

  final FloatingImageItem item;
  final Future<File> fileFuture;
  final bool selected;
  final Color accent;
  final double pageWidth;
  final double pageHeight;
  final VoidCallback onTap;
  final ValueChanged<FloatingImageItem> onPreviewChange;
  final ValueChanged<FloatingImageItem> onCommit;
  final VoidCallback onToggleLock;
  final VoidCallback onBringFront;
  final VoidCallback onSendBack;
  final VoidCallback onEditCaption;
  final VoidCallback onDelete;

  @override
  State<_FloatingImageNode> createState() => _FloatingImageNodeState();
}

class _FloatingImageNodeState extends State<_FloatingImageNode> {
  FloatingImageItem? _dragStart;
  Offset _pointerStartGlobal = Offset.zero;
  double _startAngle = 0;

  void _startMove(DragStartDetails details) {
    if (widget.item.locked) return;
    _dragStart = widget.item;
    _pointerStartGlobal = details.globalPosition;
  }

  void _updateMove(DragUpdateDetails details) {
    final origin = _dragStart;
    if (origin == null || origin.locked) return;
    final box = context.findRenderObject() as RenderBox?;
    // Converte delta global para coordenadas lógicas da folha (respeita zoom).
    final scale = box != null && box.size.width > 0
        ? (box.localToGlobal(Offset(box.size.width, 0)) -
                box.localToGlobal(Offset.zero))
            .distance /
            box.size.width
        : 1.0;
    final safeScale = scale <= 0.05 ? 1.0 : scale;
    final delta = (details.globalPosition - _pointerStartGlobal) / safeScale;
    final nextX = (origin.x + delta.dx)
        .clamp(0.0, math.max(0.0, widget.pageWidth - 48))
        .toDouble();
    final nextY = (origin.y + delta.dy).clamp(0.0, 23000.0).toDouble();
    widget.onPreviewChange(origin.copyWith(x: nextX, y: nextY));
  }

  void _endDrag() {
    if (_dragStart == null) return;
    _dragStart = null;
    widget.onCommit(widget.item);
  }

  void _startResize(DragStartDetails details) {
    if (widget.item.locked) return;
    _dragStart = widget.item;
    _pointerStartGlobal = details.globalPosition;
  }

  void _updateResize(
    DragUpdateDetails details, {
    required bool left,
    required bool top,
  }) {
    final origin = _dragStart;
    if (origin == null || origin.locked) return;
    final box = context.findRenderObject() as RenderBox?;
    final scale = box != null && box.size.width > 0
        ? (box.localToGlobal(Offset(box.size.width, 0)) -
                box.localToGlobal(Offset.zero))
            .distance /
            box.size.width
        : 1.0;
    final safeScale = scale <= 0.05 ? 1.0 : scale;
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

    widget.onPreviewChange(
      origin.copyWith(x: nextX, y: nextY, width: nextW, height: nextH),
    );
  }

  void _startRotate(DragStartDetails details) {
    if (widget.item.locked) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final center = box.localToGlobal(
      Offset(widget.item.width / 2, widget.item.height / 2),
    );
    _dragStart = widget.item;
    _startAngle = math.atan2(
      details.globalPosition.dy - center.dy,
      details.globalPosition.dx - center.dx,
    );
  }

  void _updateRotate(DragUpdateDetails details) {
    final origin = _dragStart;
    if (origin == null || origin.locked) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final center = box.localToGlobal(
      Offset(origin.width / 2, origin.height / 2),
    );
    final current = math.atan2(
      details.globalPosition.dy - center.dy,
      details.globalPosition.dx - center.dx,
    );
    var nextRot = origin.rotation + (current - _startAngle);
    // Snap magnético suave em múltiplos de 90° (dentro de 5°).
    const step = math.pi / 2;
    final nearest = (nextRot / step).round() * step;
    if ((nextRot - nearest).abs() < 5 * math.pi / 180) {
      nextRot = nearest;
    }
    widget.onPreviewChange(origin.copyWith(rotation: nextRot));
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.selected)
          Transform.translate(
            offset: const Offset(0, -6),
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(20),
              color: theme.colorScheme.surface,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Wrap(
                  spacing: 0,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _MiniAction(
                      tooltip: item.locked ? 'Destravar imagem' : 'Travar posição',
                      icon: item.locked ? LucideIcons.lock : LucideIcons.lockOpen,
                      active: item.locked,
                      onPressed: widget.onToggleLock,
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
          ),
        Transform.rotate(
          angle: item.rotation,
          child: SizedBox(
            width: item.width,
            height: item.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onTap,
                    onPanStart: _startMove,
                    onPanUpdate: _updateMove,
                    onPanEnd: (_) => _endDrag(),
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
                                ? Border.all(color: widget.accent, width: 2)
                                : null,
                            boxShadow: widget.selected
                                ? [
                                    BoxShadow(
                                      color:
                                          widget.accent.withValues(alpha: 0.22),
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
                                    color: theme
                                        .colorScheme.surfaceContainerHighest,
                                    child: const Center(
                                      child: Icon(Icons.broken_image_outlined),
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
                                  errorBuilder: (_, __, ___) => const Center(
                                    child: Icon(Icons.broken_image_outlined),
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
                // 4 alças de redimensionamento com alvo tátil generoso (44×44) para Android.
                if (widget.selected && !item.locked) ...[
                  _CornerHandle(
                    left: -22,
                    top: -22,
                    cursor: SystemMouseCursors.resizeUpLeftDownRight,
                    accent: widget.accent,
                    onPanStart: _startResize,
                    onPanUpdate: (d) =>
                        _updateResize(d, left: true, top: true),
                    onPanEnd: (_) => _endDrag(),
                  ),
                  _CornerHandle(
                    right: -22,
                    top: -22,
                    cursor: SystemMouseCursors.resizeUpRightDownLeft,
                    accent: widget.accent,
                    onPanStart: _startResize,
                    onPanUpdate: (d) =>
                        _updateResize(d, left: false, top: true),
                    onPanEnd: (_) => _endDrag(),
                  ),
                  _CornerHandle(
                    left: -22,
                    bottom: -22,
                    cursor: SystemMouseCursors.resizeUpRightDownLeft,
                    accent: widget.accent,
                    onPanStart: _startResize,
                    onPanUpdate: (d) =>
                        _updateResize(d, left: true, top: false),
                    onPanEnd: (_) => _endDrag(),
                  ),
                  _CornerHandle(
                    right: -22,
                    bottom: -22,
                    cursor: SystemMouseCursors.resizeUpLeftDownRight,
                    accent: widget.accent,
                    onPanStart: _startResize,
                    onPanUpdate: (d) =>
                        _updateResize(d, left: false, top: false),
                    onPanEnd: (_) => _endDrag(),
                  ),
                  // Alça de rotação inferior central (alvo tátil 44×44).
                  Positioned(
                    bottom: -38,
                    left: (item.width / 2) - 22,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: _startRotate,
                        onPanUpdate: _updateRotate,
                        onPanEnd: (_) => _endDrag(),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: Colors.white,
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
                                size: 14,
                                color: widget.accent,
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
        if (item.caption.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.8),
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
