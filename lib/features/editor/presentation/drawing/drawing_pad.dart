import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/pen_input.dart';
import '../../domain/ink_stroke.dart';

enum InkTool { pen, marker, eraser, select, ruler }

const _tools = {
  InkTool.pen: ('Caneta', Icons.edit_outlined),
  InkTool.marker: ('Marca-texto', Icons.border_color_outlined),
  InkTool.eraser: ('Borracha', Icons.auto_fix_normal),
  InkTool.select: ('Selecionar e mover', Icons.select_all),
  InkTool.ruler: ('Régua', Icons.straighten),
};

/// Lousa de escrita à mão e desenho com baixa latência: separa traços fixos
/// (`RepaintBoundary` + [InkPagePainter]) da camada ativa repintada via
/// [ValueNotifier] sem reconstruir a árvore de widgets durante o movimento.
class DrawingPad extends StatefulWidget {
  const DrawingPad({
    super.key,
    required this.initial,
    required this.onChanged,
    this.initialPaper = DrawingPaperStyle.blank,
    this.onPaperChanged,
    this.initialDrawWithFinger = false,
  });

  final List<InkStroke> initial;
  final ValueChanged<List<InkStroke>> onChanged;
  final DrawingPaperStyle initialPaper;
  final ValueChanged<DrawingPaperStyle>? onPaperChanged;
  final bool initialDrawWithFinger;

  @override
  State<DrawingPad> createState() => _DrawingPadState();
}

class _DrawingPadState extends State<DrawingPad> {
  static const int _maxHistory = 60;
  static const Duration _palmGraceWindow = Duration(milliseconds: 500);

  late List<InkStroke> strokes = List.unmodifiable(widget.initial);
  late DrawingPaperStyle _paper = widget.initialPaper;
  final List<List<InkStroke>> undo = [];
  final List<List<InkStroke>> redo = [];
  final ValueNotifier<int> _liveTick = ValueNotifier<int>(0);

  InkTool tool = InkTool.pen;
  InkTool gestureTool = InkTool.pen;
  int color = 0xff1d2535;
  double width = 5;
  late bool finger = widget.initialDrawWithFinger;
  bool activePen = false;
  int? pointer;
  Duration? lastPen;

  List<InkPoint> draft = [];
  Path live = Path();
  Offset start = Offset.zero;
  Offset last = Offset.zero;
  Offset translation = Offset.zero;
  Offset? _hoverPos;
  bool _hoverEraser = false;
  bool moving = false;
  Set<String> selected = {};
  Set<String> erased = {};
  Rect? marquee;

  List<InkStroke> _cachedFixed = const [];
  List<InkStroke>? _cachedSource;
  int _cachedErasedCount = -1;
  bool _cachedMoving = false;
  Set<String> _cachedSelected = const {};

  @override
  void dispose() {
    _liveTick.dispose();
    super.dispose();
  }

  void _bumpLive() => _liveTick.value++;

  List<InkStroke> _fixedStrokes() {
    final sameSource = identical(_cachedSource, strokes) &&
        _cachedErasedCount == erased.length &&
        _cachedMoving == moving &&
        identical(_cachedSelected, selected);
    if (sameSource) return _cachedFixed;

    _cachedSource = strokes;
    _cachedErasedCount = erased.length;
    _cachedMoving = moving;
    _cachedSelected = selected;
    _cachedFixed = erased.isEmpty && !moving
        ? strokes
        : strokes
            .where(
              (s) =>
                  !erased.contains(s.id) &&
                  !(moving && selected.contains(s.id)),
            )
            .toList(growable: false);
    return _cachedFixed;
  }

  void resetGesture() {
    pointer = null;
    activePen = false;
    draft = [];
    live = Path();
    marquee = null;
    translation = Offset.zero;
    moving = false;
    erased = {};
    _bumpLive();
  }

  void commit(List<InkStroke> next) {
    undo.add(strokes);
    if (undo.length > _maxHistory) undo.removeAt(0);
    redo.clear();
    strokes = List.unmodifiable(next);
    widget.onChanged(strokes);
  }

  void history(bool backwards) {
    final from = backwards ? undo : redo;
    final to = backwards ? redo : undo;
    if (from.isEmpty || pointer != null) return;
    setState(() {
      to.add(strokes);
      strokes = from.removeLast();
      selected = {};
      _bumpLive();
    });
    widget.onChanged(strokes);
  }

  void _deleteSelection() {
    if (selected.isEmpty || pointer != null) return;
    setState(() {
      commit(strokes.where((s) => !selected.contains(s.id)).toList());
      selected = {};
      _bumpLive();
    });
  }

  void _duplicateSelection() {
    if (selected.isEmpty || pointer != null) return;
    setState(() {
      final clones = <InkStroke>[];
      final newIds = <String>{};
      for (final s in strokes) {
        if (!selected.contains(s.id)) continue;
        final copy = s.duplicated();
        clones.add(copy);
        newIds.add(copy.id);
      }
      if (clones.isNotEmpty) {
        commit([...strokes, ...clones]);
        selected = newIds;
        _bumpLive();
      }
    });
  }

  void _applyColor(int nextColor) {
    setState(() {
      color = nextColor;
      if (tool == InkTool.select && selected.isNotEmpty && pointer == null) {
        final newIds = <String>{};
        final updated = strokes.map((s) {
          if (!selected.contains(s.id)) return s;
          final recolored = s.recolored(nextColor);
          newIds.add(recolored.id);
          return recolored;
        }).toList();
        commit(updated);
        selected = newIds;
        _bumpLive();
      }
    });
  }

  void _applyWidth(double nextWidth) {
    setState(() {
      width = nextWidth;
      if (tool == InkTool.select && selected.isNotEmpty && pointer == null) {
        final newIds = <String>{};
        final updated = strokes.map((s) {
          if (!selected.contains(s.id)) return s;
          final resized = s.resized(nextWidth);
          newIds.add(resized.id);
          return resized;
        }).toList();
        commit(updated);
        selected = newIds;
        _bumpLive();
      }
    });
  }

  void _clearPage() {
    if (strokes.isEmpty || pointer != null) return;
    setState(() {
      commit(const []);
      selected = {};
      _bumpLive();
    });
  }

  Rect? get selectedBounds {
    Rect? box;
    for (final s in strokes.where((s) => selected.contains(s.id))) {
      box = box == null ? s.bounds : box.expandToInclude(s.bounds);
    }
    return box;
  }

  Offset position(PointerEvent e, double scale) => Offset(
        (e.localPosition.dx / scale).clamp(0.0, inkPage.width),
        (e.localPosition.dy / scale).clamp(0.0, inkPage.height),
      );

  InkPoint read(PointerEvent e, double scale) =>
      PenInput.sample(e, position(e, scale), View.of(context).devicePixelRatio)
          .point;

  void _onHover(PointerHoverEvent e, double scale) {
    final pos = position(e, scale);
    final input =
        PenInput.sample(e, pos, View.of(context).devicePixelRatio);
    if (input.pen) {
      // Atualiza a janela de rejeição de palma antes mesmo da ponta tocar na tela.
      lastPen = e.timeStamp;
    }
    _hoverPos = pos;
    _hoverEraser = input.eraser || tool == InkTool.eraser;
    _bumpLive();
  }

  void down(PointerDownEvent e, double scale) {
    final input = PenInput.sample(
      e,
      position(e, scale),
      View.of(context).devicePixelRatio,
    );
    if (input.pen) {
      lastPen = e.timeStamp;
      if (pointer != null && !activePen) resetGesture();
    } else if (e.kind == PointerDeviceKind.touch) {
      if (PenInput.isLikelyPalm(e)) return;
      if (!finger ||
          (lastPen != null && (e.timeStamp - lastPen!) < _palmGraceWindow)) {
        return;
      }
    } else if (e.kind != PointerDeviceKind.mouse ||
        e.buttons != kPrimaryMouseButton) {
      return;
    }
    if (pointer != null) return;

    setState(() {
      pointer = e.pointer;
      activePen = input.pen;
      gestureTool = input.eraser ? InkTool.eraser : tool;
      start = last = input.point.position;
      _hoverPos = start;
      _hoverEraser = gestureTool == InkTool.eraser;
      if (gestureTool == InkTool.select) {
        moving = selectedBounds?.inflate(5 / scale).contains(start) ?? false;
        if (!moving) {
          selected = {};
          marquee = Rect.fromPoints(start, start);
        }
      } else if (gestureTool == InkTool.eraser) {
        selected = {};
        erase(start, start, scale);
      } else {
        selected = {};
        draft = [input.point];
        live = Path();
        InkStroke.append(
          live,
          null,
          input.point,
          width,
          gestureTool == InkTool.marker,
        );
      }
      _bumpLive();
    });
  }

  bool erase(Offset a, Offset b, double scale) {
    final before = erased.length;
    for (final s in strokes) {
      if (!erased.contains(s.id) && s.touches(a, b, 7 / scale)) {
        erased.add(s.id);
      }
    }
    return erased.length != before;
  }

  bool update(InkPoint point, double scale) {
    var erasedChanged = false;
    final pos = point.position;
    _hoverPos = pos;

    if (gestureTool == InkTool.eraser) {
      erasedChanged = erase(last, pos, scale);
    } else if (gestureTool == InkTool.select) {
      if (moving) {
        final box = selectedBounds!;
        translation = Offset(
          (pos.dx - start.dx).clamp(
            math.min(0.0, -box.left),
            math.max(0.0, inkPage.width - box.right),
          ),
          (pos.dy - start.dy).clamp(
            math.min(0.0, -box.top),
            math.max(0.0, inkPage.height - box.bottom),
          ),
        );
      } else {
        marquee = Rect.fromPoints(start, pos);
      }
    } else if (gestureTool == InkTool.ruler) {
      final snappedPos = InkStroke.snapRulerEnd(
        draft.first.position,
        pos,
        forceSnap: HardwareKeyboard.instance.isShiftPressed,
      );
      final snappedPoint = InkPoint(
        snappedPos,
        point.pressure,
        point.tilt,
        point.orientation,
      );
      draft = [draft.first, snappedPoint];
      live = Path();
      InkStroke.append(live, null, draft.first, width, false);
      InkStroke.append(live, draft.first, snappedPoint, width, false);
    } else if ((pos - last).distanceSquared > 0.015) {
      InkStroke.append(
        live,
        draft.last,
        point,
        width,
        gestureTool == InkTool.marker,
      );
      draft.add(point);
    }
    last = pos;
    return erasedChanged;
  }

  void move(PointerMoveEvent e, double scale) {
    if (e.pointer != pointer) return;
    if (activePen) lastPen = e.timeStamp;
    final p = read(e, scale);
    final erasedChanged = update(p, scale);
    // Evita reconstruir toda a árvore de widgets a 120–240 Hz; repinta só o overlay.
    if (erasedChanged) {
      setState(_bumpLive);
    } else {
      _bumpLive();
    }
  }

  void up(PointerUpEvent e, double scale) {
    if (e.pointer != pointer) return;
    if (activePen) lastPen = e.timeStamp;
    final end = position(e, scale);
    setState(() {
      if (end != last) {
        final p = draft.isEmpty ? read(e, scale) : draft.last;
        update(InkPoint(end, p.pressure, p.tilt, p.orientation), scale);
      }
      if (gestureTool == InkTool.eraser) {
        if (erased.isNotEmpty) {
          commit(strokes.where((s) => !erased.contains(s.id)).toList());
        }
      } else if (gestureTool == InkTool.select) {
        if (moving && translation != Offset.zero) {
          final ids = <String>{};
          final moved = strokes.map((s) {
            if (!selected.contains(s.id)) return s;
            final next = s.moved(translation);
            ids.add(next.id);
            return next;
          }).toList();
          commit(moved);
          selected = ids;
        } else if (!moving) {
          if ((last - start).distance * scale < 5) {
            final hit = strokes.reversed
                .where((s) => s.touches(last, last, 5 / scale))
                .firstOrNull;
            selected = {if (hit != null) hit.id};
          } else {
            selected = {
              for (final s in strokes)
                if (s.intersects(marquee!)) s.id,
            };
          }
        }
      } else if (draft.isNotEmpty) {
        commit([
          ...strokes,
          InkStroke(InkStroke.uuid.v4(), gestureTool.name, color, width, draft),
        ]);
      }
      resetGesture();
    });
  }

  static const colors = {
    0xff1d2535: 'Grafite',
    0xff2563eb: 'Azul',
    0xffd53939: 'Vermelho',
    0xff13795b: 'Verde',
    0xff804ac5: 'Roxo',
    0xffea580c: 'Laranja',
    0xffffc400: 'Amarelo',
    0xff0891b2: 'Ciano',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fixed = _fixedStrokes();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
            history(true),
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () =>
            history(true),
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): () =>
            history(false),
        const SingleActivator(
          LogicalKeyboardKey.keyZ,
          control: true,
          shift: true,
        ): () => history(false),
        const SingleActivator(
          LogicalKeyboardKey.keyZ,
          meta: true,
          shift: true,
        ): () => history(false),
        const SingleActivator(LogicalKeyboardKey.delete): _deleteSelection,
        const SingleActivator(LogicalKeyboardKey.backspace): _deleteSelection,
      },
      child: Focus(
        autofocus: true,
        child: Dialog.fullscreen(
          child: SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Voltar à nota',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    Expanded(
                      child: Text(
                        'Desenho',
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Desfazer traço',
                      onPressed: undo.isEmpty || pointer != null
                          ? null
                          : () => history(true),
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: 'Refazer traço',
                      onPressed: redo.isEmpty || pointer != null
                          ? null
                          : () => history(false),
                      icon: const Icon(Icons.redo),
                    ),
                    IconButton(
                      tooltip: 'Limpar folha',
                      onPressed: strokes.isEmpty || pointer != null
                          ? null
                          : _clearPage,
                      icon: const Icon(Icons.layers_clear_outlined),
                    ),
                  ],
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      for (final entry in _tools.entries)
                        IconButton(
                          isSelected: tool == entry.key,
                          style: IconButton.styleFrom(
                            backgroundColor: tool == entry.key
                                ? theme.colorScheme.secondaryContainer
                                : null,
                          ),
                          tooltip: entry.value.$1,
                          onPressed: () => setState(() {
                            resetGesture();
                            tool = entry.key;
                            selected = {};
                            if (tool == InkTool.marker && color == 0xff1d2535) {
                              color = 0xffffc400;
                            }
                          }),
                          icon: Icon(entry.value.$2),
                        ),
                      if (tool == InkTool.select) ...[
                        IconButton(
                          tooltip: 'Duplicar seleção',
                          icon: const Icon(Icons.copy_all_outlined),
                          onPressed: selected.isEmpty || pointer != null
                              ? null
                              : _duplicateSelection,
                        ),
                        IconButton(
                          tooltip: 'Apagar seleção',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: selected.isEmpty || pointer != null
                              ? null
                              : _deleteSelection,
                        ),
                      ],
                      PopupMenuButton<int>(
                        tooltip: 'Cor do traço',
                        initialValue: color,
                        onSelected: _applyColor,
                        icon: Icon(Icons.circle, color: Color(color)),
                        itemBuilder: (_) => [
                          for (final c in colors.entries)
                            PopupMenuItem(
                              value: c.key,
                              child: Row(
                                children: [
                                  Icon(Icons.circle, color: Color(c.key)),
                                  const SizedBox(width: 8),
                                  Text(c.value),
                                ],
                              ),
                            ),
                        ],
                      ),
                      PopupMenuButton<double>(
                        tooltip: 'Espessura',
                        initialValue: width,
                        onSelected: _applyWidth,
                        icon: const Icon(Icons.line_weight),
                        itemBuilder: (_) => [
                          for (final v in [2.0, 5.0, 9.0, 15.0])
                            PopupMenuItem(
                              value: v,
                              child: Text('${v.toInt()} px'),
                            ),
                        ],
                      ),
                      PopupMenuButton<DrawingPaperStyle>(
                        tooltip: 'Fundo do papel',
                        initialValue: _paper,
                        onSelected: (style) {
                          setState(() => _paper = style);
                          widget.onPaperChanged?.call(style);
                        },
                        icon: const Icon(Icons.grid_on_outlined),
                        itemBuilder: (_) => [
                          for (final s in DrawingPaperStyle.values)
                            PopupMenuItem(value: s, child: Text(s.label)),
                        ],
                      ),
                      const SizedBox(width: 4),
                      FilterChip(
                        label: const Text('Desenhar com o dedo'),
                        selected: finger,
                        onSelected: (v) => setState(() => finger = v),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ColoredBox(
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: LayoutBuilder(
                      builder: (context, limits) {
                        final scale = math.min(
                          limits.maxWidth / inkPage.width,
                          limits.maxHeight / inkPage.height,
                        );
                        if (scale <= 0) return const SizedBox.shrink();
                        return Center(
                          child: SizedBox(
                            width: inkPage.width * scale,
                            height: inkPage.height * scale,
                            child: MouseRegion(
                              onExit: (_) {
                                _hoverPos = null;
                                _bumpLive();
                              },
                              child: Listener(
                                key: const ValueKey('drawing-input'),
                                behavior: HitTestBehavior.opaque,
                                onPointerHover: (e) => _onHover(e, scale),
                                onPointerDown: (e) => down(e, scale),
                                onPointerMove: (e) => move(e, scale),
                                onPointerUp: (e) => up(e, scale),
                                onPointerCancel: (e) {
                                  if (e.pointer == pointer) {
                                    setState(resetGesture);
                                  }
                                },
                                child: ClipRect(
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      RepaintBoundary(
                                        child: CustomPaint(
                                          painter: InkPagePainter(
                                            fixed,
                                            paper: _paper,
                                          ),
                                        ),
                                      ),
                                      RepaintBoundary(
                                        child: CustomPaint(
                                          painter: _OverlayPainter(
                                            repaint: _liveTick,
                                            state: this,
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
          ),
        ),
      ),
    );
  }
}

/// Renderiza o papel (em branco, pautado, quadriculado ou pontilhado) e todos
/// os traços vetoriais finalizados na página lógica `1000 × 720`.
class InkPagePainter extends CustomPainter {
  const InkPagePainter(
    this.strokes, {
    this.paper = DrawingPaperStyle.blank,
  });

  final List<InkStroke> strokes;
  final DrawingPaperStyle paper;

  static void paintStroke(Canvas canvas, InkStroke s) {
    canvas.drawPath(
      s.geometry,
      Paint()..color = Color(s.argb).withValues(alpha: s.opacity),
    );
  }

  void _paintPaper(Canvas canvas) {
    if (paper == DrawingPaperStyle.blank) return;
    final guide = Paint()
      ..color = const Color(0xFFD6DEE8)
      ..strokeWidth = 1.0;

    switch (paper) {
      case DrawingPaperStyle.lined:
        const step = 36.0;
        for (var y = step * 2; y < inkPage.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(inkPage.width, y), guide);
        }
        final margin = Paint()
          ..color = const Color(0xFFFCA5A5)
          ..strokeWidth = 1.2;
        canvas.drawLine(
          const Offset(88, 0),
          Offset(88, inkPage.height),
          margin,
        );
      case DrawingPaperStyle.grid:
        const step = 30.0;
        for (var x = step; x < inkPage.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, inkPage.height), guide);
        }
        for (var y = step; y < inkPage.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(inkPage.width, y), guide);
        }
      case DrawingPaperStyle.dotted:
        const step = 30.0;
        final dot = Paint()..color = const Color(0xFFBCC7D6);
        for (var y = step; y < inkPage.height; y += step) {
          for (var x = step; x < inkPage.width; x += step) {
            canvas.drawCircle(Offset(x, y), 1.4, dot);
          }
        }
      case DrawingPaperStyle.blank:
        break;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(Colors.white, BlendMode.src);
    canvas.scale(size.width / inkPage.width, size.height / inkPage.height);
    _paintPaper(canvas);
    for (final s in strokes) {
      paintStroke(canvas, s);
    }
  }

  @override
  bool shouldRepaint(InkPagePainter old) =>
      old.strokes != strokes || old.paper != paper;
}

class _OverlayPainter extends CustomPainter {
  _OverlayPainter({
    required Listenable repaint,
    required this.state,
  }) : super(repaint: repaint);

  final _DrawingPadState state;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / inkPage.width;
    canvas.scale(scale);

    // Traço em andamento (caneta, marca-texto ou régua).
    final isMarker = state.gestureTool == InkTool.marker;
    canvas.drawPath(
      state.live,
      Paint()..color = Color(state.color).withValues(alpha: isMarker ? 0.34 : 1),
    );

    // Guia visual de linha reta e ângulo quando a régua está ativa.
    if (state.pointer != null &&
        state.gestureTool == InkTool.ruler &&
        state.draft.length == 2) {
      final a = state.draft.first.position;
      final b = state.draft.last.position;
      final diff = b - a;
      final degrees =
          ((math.atan2(diff.dy, diff.dx) * 180 / math.pi).round() % 360 + 360) %
              360;
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = const Color(0x662563EB)
          ..strokeWidth = 1.2 / scale,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '$degrees°',
          style: TextStyle(
            fontSize: 12 / scale,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF1D4ED8),
            backgroundColor: const Color(0xDDFFFFFF),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, b + Offset(8 / scale, -18 / scale));
    }

    if (state.marquee != null) {
      canvas.drawRect(state.marquee!, Paint()..color = const Color(0x282563EB));
    }

    final selection = state.selectedBounds;
    final movingStrokes = state.moving
        ? state.strokes.where((s) => state.selected.contains(s.id)).toList()
        : const <InkStroke>[];

    canvas.save();
    canvas.translate(state.translation.dx, state.translation.dy);
    for (final s in movingStrokes) {
      InkPagePainter.paintStroke(canvas, s);
    }
    for (final box in [selection, state.marquee].whereType<Rect>()) {
      canvas.drawRect(
        box.inflate(2),
        Paint()
          ..color = const Color(0xFF2563EB)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / scale,
      );
    }
    canvas.restore();

    // Cursor de prévia da caneta / borracha durante hover da mesa digitalizadora.
    final hover = state._hoverPos;
    if (hover != null && state.tool != InkTool.select) {
      final radius = state._hoverEraser
          ? 8 / scale
          : math.max(2.5 / scale, state.width * 0.55);
      canvas.drawCircle(
        hover,
        radius,
        Paint()
          ..color = state._hoverEraser
              ? const Color(0xFFDC2626)
              : Color(state.color).withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4 / scale,
      );
    }
  }

  @override
  bool shouldRepaint(_OverlayPainter old) => old.state != state;
}
