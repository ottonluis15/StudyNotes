import 'dart:async';
import 'dart:math' as math;

import 'package:appflowy_editor/appflowy_editor.dart' hide Path;
import 'package:flutter/material.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../application/pen_input.dart';
import '../../domain/ink_stroke.dart';
import '../drawing/drawing_pad.dart';

/// Bloco de desenho e escrita à mão integrado ao documento da nota.
/// Permite escrita direta com caneta/mesa no próprio fluxo da nota ou abertura
/// da lousa expandida ([DrawingPad]) com todas as ferramentas.
class DrawingBlockBuilder extends BlockComponentBuilder {
  DrawingBlockBuilder(this.editor);

  final EditorState editor;

  @override
  BlockComponentWidget build(BlockComponentContext context) => _DrawingBlock(
        key: context.node.key,
        node: context.node,
        editor: editor,
      );
}

class _DrawingBlock extends BlockComponentStatefulWidget {
  const _DrawingBlock({
    super.key,
    required super.node,
    required this.editor,
  }) : super(configuration: const BlockComponentConfiguration());

  final EditorState editor;

  @override
  State<_DrawingBlock> createState() => _DrawingBlockState();
}

class _DrawingBlockState extends State<_DrawingBlock> {
  static const int _inlineColor = 0xff1d2535;
  static const double _inlineWidth = 5;

  final ValueNotifier<int> _inlineTick = ValueNotifier<int>(0);
  List<InkStroke> _strokes = const [];
  String? _revision;
  bool _initialized = false;

  int? _inlinePointer;
  bool _inlineEraser = false;
  bool _ignoreNextTap = false;
  List<InkPoint> _inlineDraft = [];
  Path _inlineLivePath = Path();
  Offset _inlineLast = Offset.zero;
  final Set<String> _inlineErased = {};

  bool _autoOpened = false;

  @override
  void initState() {
    super.initState();
    if (widget.node.attributes['_autoOpen'] == true && !_autoOpened) {
      _autoOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_edit());
      });
    }
  }

  @override
  void dispose() {
    _inlineTick.dispose();
    super.dispose();
  }

  DrawingPaperStyle get _paper =>
      DrawingPaperStyle.fromKey(widget.node.attributes['paper']);

  void _refresh() {
    final attrs = widget.node.attributes;
    final current = attrs['inkRevision'] as String?;
    if (_initialized && _revision == current) return;
    final old = {for (final s in _strokes) s.id: s};
    _strokes = [
      for (final v in attrs['ink'] as List? ?? const [])
        old[v['id']] ?? InkStroke.read(v as Map),
    ];
    _revision = current;
    _initialized = true;
  }

  void _commitStrokes(List<InkStroke> value, {DrawingPaperStyle? paper}) {
    final editor = widget.editor;
    if (editor.isDisposed || !mounted) return;
    final next = InkStroke.uuid.v4();
    final tx = editor.transaction
      ..updateNode(widget.node, {
        'inkRevision': next,
        'ink': [for (final s in value) s.attributes],
        if (paper != null) 'paper': paper.key,
      });
    unawaited(editor.apply(tx, skipHistoryDebounce: true));
    setState(() {
      _strokes = List.unmodifiable(value);
      _revision = next;
    });
  }

  void _setPaper(DrawingPaperStyle style) {
    final editor = widget.editor;
    if (editor.isDisposed || !mounted) return;
    final tx = editor.transaction
      ..updateNode(widget.node, {'paper': style.key});
    unawaited(editor.apply(tx, skipHistoryDebounce: true));
    setState(() {});
  }

  Future<void> _edit() async {
    _refresh();
    if (!widget.editor.isDisposed) {
      widget.editor.selection = null;
    }
    final isCompact = Breakpoints.isCompact(context);
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (_) => DrawingPad(
        initial: _strokes,
        initialPaper: _paper,
        initialDrawWithFinger: isCompact,
        onChanged: _commitStrokes,
        onPaperChanged: _setPaper,
      ),
    );
  }

  Future<void> _change(String action) async {
    final node = widget.node;
    final path = node.path;
    final tx = widget.editor.transaction;
    if (action == 'remove') {
      if (node.parent?.children.length == 1) {
        tx.insertNode(path.next, paragraphNode());
      }
      tx.deleteNode(node);
    } else if (action == 'up' || action == 'down') {
      final count = node.parent?.children.length ?? 0;
      final target = path.last + (action == 'up' ? -1 : 1);
      if (target < 0 || target >= count) return;
      tx.moveNode(
        [...path.take(path.length - 1), action == 'down' ? target + 1 : target],
        node,
      );
    }
    await widget.editor.apply(tx);
  }

  Offset _inlinePosition(PointerEvent e, double scale) => Offset(
        (e.localPosition.dx / scale).clamp(0.0, inkPage.width),
        (e.localPosition.dy / scale).clamp(0.0, inkPage.height),
      );

  /// Permite escrita direta com stylus/mesa digitalizadora na prévia da nota,
  /// ignorando toques com o dedo para preservar a rolagem natural da página.
  void _onInlineDown(PointerDownEvent e, double scale) {
    final sample = PenInput.sample(
      e,
      _inlinePosition(e, scale),
      View.of(context).devicePixelRatio,
    );
    if (!sample.pen) {
      _ignoreNextTap = false;
      return;
    }
    _ignoreNextTap = true;
    if (_inlinePointer != null) return;
    _inlinePointer = e.pointer;
    _inlineEraser = sample.eraser;
    _inlineLast = sample.point.position;
    _inlineErased.clear();
    if (_inlineEraser) {
      _inlineErase(_inlineLast, _inlineLast, scale);
      setState(() => _inlineTick.value++);
    } else {
      _inlineDraft = [sample.point];
      _inlineLivePath = Path();
      InkStroke.append(_inlineLivePath, null, sample.point, _inlineWidth, false);
      _inlineTick.value++;
    }
  }

  bool _inlineErase(Offset a, Offset b, double scale) {
    final before = _inlineErased.length;
    for (final s in _strokes) {
      if (!_inlineErased.contains(s.id) && s.touches(a, b, 7 / scale)) {
        _inlineErased.add(s.id);
      }
    }
    return _inlineErased.length != before;
  }

  void _onInlineMove(PointerMoveEvent e, double scale) {
    if (e.pointer != _inlinePointer) return;
    final sample = PenInput.sample(
      e,
      _inlinePosition(e, scale),
      View.of(context).devicePixelRatio,
    );
    final pos = sample.point.position;
    if (_inlineEraser) {
      final changed = _inlineErase(_inlineLast, pos, scale);
      _inlineLast = pos;
      if (changed) setState(() {});
      return;
    }
    if ((pos - _inlineLast).distanceSquared > 0.015) {
      InkStroke.append(
        _inlineLivePath,
        _inlineDraft.last,
        sample.point,
        _inlineWidth,
        false,
      );
      _inlineDraft.add(sample.point);
      _inlineLast = pos;
      _inlineTick.value++;
    }
  }

  void _onInlineUp(PointerUpEvent e, double scale) {
    if (e.pointer != _inlinePointer) return;
    final finishedEraser = _inlineEraser;
    final finishedDraft = List<InkPoint>.of(_inlineDraft);
    final finishedErased = Set<String>.of(_inlineErased);
    _resetInline();

    if (finishedEraser) {
      if (finishedErased.isNotEmpty) {
        _commitStrokes(
          _strokes.where((s) => !finishedErased.contains(s.id)).toList(),
        );
      }
    } else if (finishedDraft.isNotEmpty) {
      _commitStrokes([
        ..._strokes,
        InkStroke(
          InkStroke.uuid.v4(),
          'pen',
          _inlineColor,
          _inlineWidth,
          finishedDraft,
        ),
      ]);
    }
  }

  void _resetInline() {
    _inlinePointer = null;
    _inlineEraser = false;
    _inlineDraft = [];
    _inlineLivePath = Path();
    _inlineErased.clear();
    _inlineTick.value++;
  }

  @override
  Widget build(BuildContext context) {
    _refresh();
    final theme = Theme.of(context);
    final node = widget.node;
    final visibleStrokes = _inlineErased.isEmpty
        ? _strokes
        : _strokes.where((s) => !_inlineErased.contains(s.id)).toList();

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 12),
              Icon(Icons.gesture, color: theme.colorScheme.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Desenho', style: theme.textTheme.labelLarge),
                    Text(
                      _strokes.isEmpty
                          ? 'Escreva com caneta ou toque em Desenhar'
                          : '${_strokes.length} ${_strokes.length == 1 ? 'traço' : 'traços'} · ${_paper.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: _edit,
                child: Text(_strokes.isEmpty ? 'Desenhar' : 'Editar desenho'),
              ),
              PopupMenuButton<String>(
                tooltip: 'Opções do desenho',
                onSelected: (v) {
                  if (v.startsWith('paper:')) {
                    _setPaper(DrawingPaperStyle.fromKey(v.substring(6)));
                  } else {
                    unawaited(_change(v));
                  }
                },
                itemBuilder: (_) => [
                  for (final style in DrawingPaperStyle.values)
                    PopupMenuItem(
                      value: 'paper:${style.key}',
                      child: Row(
                        children: [
                          Icon(
                            _paper == style ? Icons.check : Icons.grid_on,
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Text('Papel: ${style.label}'),
                        ],
                      ),
                    ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'up',
                    enabled: node.path.last > 0,
                    child: const Text('Mover para cima'),
                  ),
                  PopupMenuItem(
                    value: 'down',
                    enabled: node.path.last + 1 <
                        (node.parent?.children.length ?? 0),
                    child: const Text('Mover para baixo'),
                  ),
                  const PopupMenuItem(
                    value: 'remove',
                    child: Text('Remover desenho'),
                  ),
                ],
              ),
            ],
          ),
          Semantics(
            label: 'Prévia do desenho',
            button: true,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: LayoutBuilder(
                builder: (context, limits) {
                  final maxH = limits.maxHeight.isFinite
                      ? limits.maxHeight
                      : 260.0;
                  final scale = math.min(
                    limits.maxWidth / inkPage.width,
                    maxH / inkPage.height,
                  );
                  if (scale <= 0) return const SizedBox.shrink();
                  return Center(
                    child: SizedBox(
                      width: inkPage.width * scale,
                      height: inkPage.height * scale,
                      child: Listener(
                        key: const ValueKey('inline-drawing-canvas'),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (e) => _onInlineDown(e, scale),
                        onPointerMove: (e) => _onInlineMove(e, scale),
                        onPointerUp: (e) => _onInlineUp(e, scale),
                        onPointerCancel: (e) {
                          if (e.pointer == _inlinePointer) {
                            setState(_resetInline);
                          }
                        },
                        child: GestureDetector(
                          onTap: () {
                            if (_ignoreNextTap) {
                              _ignoreNextTap = false;
                              return;
                            }
                            unawaited(_edit());
                          },
                          child: ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: CustomPaint(
                                    painter: InkPagePainter(
                                      visibleStrokes,
                                      paper: _paper,
                                    ),
                                  ),
                                ),
                                RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _InlineLivePainter(
                                      repaint: _inlineTick,
                                      pathGetter: () => _inlineLivePath,
                                      color: _inlineColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineLivePainter extends CustomPainter {
  _InlineLivePainter({
    required Listenable repaint,
    required this.pathGetter,
    required this.color,
  }) : super(repaint: repaint);

  final Path Function() pathGetter;
  final int color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / inkPage.width, size.height / inkPage.height);
    canvas.drawPath(pathGetter(), Paint()..color = Color(color));
  }

  @override
  bool shouldRepaint(_InlineLivePainter old) => old.color != color;
}
