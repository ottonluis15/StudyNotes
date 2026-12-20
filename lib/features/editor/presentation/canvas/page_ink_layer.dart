import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/pen_input.dart';
import '../../application/stroke_smoothing.dart';
import '../../domain/ink_stroke.dart';
import '../../domain/note_page_config.dart';

/// Ferramentas disponíveis na camada de tinta unificada (estilo Procreate/Krita
/// enxuto para anotações de estudo).
enum PageInkTool {
  pen('pen', 'Caneta esferográfica'),
  fountain('fountain', 'Caneta tinteiro'),
  pencil('pencil', 'Lápis'),
  marker('marker', 'Marca-texto'),
  fill('fill', 'Balde (preencher forma)'),
  eraserStroke('eraser_stroke', 'Borracha de traço'),
  eraserPrecision('eraser_precision', 'Borracha de precisão'),
  select('select', 'Selecionar e mover'),
  ruler('ruler', 'Régua');

  const PageInkTool(this.storageKey, this.label);

  final String storageKey;
  final String label;

  bool get isBrush =>
      this == pen || this == fountain || this == pencil || this == marker;
  bool get isEraser => this == eraserStroke || this == eraserPrecision;
}

/// Controlador reativo de estado da camada de tinta da folha unificada.
class PageInkController extends ChangeNotifier {
  PageInkController({
    List<InkStroke> initialStrokes = const [],
    bool drawWithFinger = true,
  })  : _strokes = List.unmodifiable(initialStrokes),
        _drawWithFinger = drawWithFinger;

  static const int maxHistory = 60;

  static const Map<int, String> palette = {
    0xFF1D2535: 'Grafite',
    0xFF000000: 'Preto',
    0xFF2563EB: 'Azul',
    0xFFD53939: 'Vermelho',
    0xFF13795B: 'Verde',
    0xFF804AC5: 'Roxo',
    0xFFEA580C: 'Laranja',
    0xFFFFC400: 'Amarelo',
    0xFF0891B2: 'Ciano',
    0xFFFFFFFF: 'Branco',
  };

  List<InkStroke> _strokes;
  final List<List<InkStroke>> _undo = [];
  final List<List<InkStroke>> _redo = [];

  PageInkTool _tool = PageInkTool.pen;
  int _color = 0xFF1D2535;
  double _width = 4.5;
  double _opacity = 1.0;
  StrokeStabilizerLevel _stabilizer = StrokeStabilizerLevel.smooth;
  bool _quickShapeEnabled = true;
  bool _drawWithFinger;
  Set<String> _selectedIds = const {};

  List<InkStroke> get strokes => _strokes;
  PageInkTool get tool => _tool;
  int get color => _color;
  double get width => _width;
  double get opacity => _opacity;
  StrokeStabilizerLevel get stabilizer => _stabilizer;
  bool get quickShapeEnabled => _quickShapeEnabled;
  bool get drawWithFinger => _drawWithFinger;
  Set<String> get selectedIds => _selectedIds;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  ValueChanged<List<InkStroke>>? onStrokesCommitted;

  void replaceAll(List<InkStroke> next) {
    _strokes = List.unmodifiable(next);
    _undo.clear();
    _redo.clear();
    _selectedIds = const {};
    notifyListeners();
  }

  /// Sincroniza ferramenta, cor, espessura, opacidade e preferências de pincel
  /// com outro controlador de folha (sem alterar traços ou histórico).
  void copyBrushSettingsFrom(PageInkController other) {
    final changed = _tool != other._tool ||
        _color != other._color ||
        _width != other._width ||
        _opacity != other._opacity ||
        _stabilizer != other._stabilizer ||
        _quickShapeEnabled != other._quickShapeEnabled ||
        _drawWithFinger != other._drawWithFinger;
    if (!changed) return;
    _tool = other._tool;
    _color = other._color;
    _width = other._width;
    _opacity = other._opacity;
    _stabilizer = other._stabilizer;
    _quickShapeEnabled = other._quickShapeEnabled;
    _drawWithFinger = other._drawWithFinger;
    notifyListeners();
  }

  void setTool(PageInkTool next) {
    if (_tool == next) return;
    final previous = _tool;
    _tool = next;
    _selectedIds = const {};
    if (next == PageInkTool.marker) {
      if (_color == 0xFF1D2535 || _color == 0xFF000000) {
        _color = 0xFFFFC400;
      }
      _opacity = 0.36;
      if (_width < 10) _width = 14;
    } else if (next == PageInkTool.pencil) {
      _opacity = 0.72;
      if (_width > 12) _width = 4.0;
    } else if (next == PageInkTool.fill) {
      if (previous == PageInkTool.marker) _opacity = 1.0;
    } else if (next == PageInkTool.pen || next == PageInkTool.fountain) {
      _opacity = 1.0;
      if (_width > 14) _width = 4.5;
    }
    notifyListeners();
  }

  void setColor(int nextArgb) {
    _color = nextArgb;
    if (_tool == PageInkTool.select && _selectedIds.isNotEmpty) {
      final newIds = <String>{};
      final updated = _strokes.map((s) {
        if (!_selectedIds.contains(s.id)) return s;
        final recolored = s.recolored(nextArgb);
        newIds.add(recolored.id);
        return recolored;
      }).toList();
      commitStrokes(updated);
      _selectedIds = newIds;
    }
    notifyListeners();
  }

  void setWidth(double nextWidth) {
    _width = nextWidth.clamp(1.5, 28.0);
    if (_tool == PageInkTool.select && _selectedIds.isNotEmpty) {
      final newIds = <String>{};
      final updated = _strokes.map((s) {
        if (!_selectedIds.contains(s.id)) return s;
        final resized = s.resized(_width);
        newIds.add(resized.id);
        return resized;
      }).toList();
      commitStrokes(updated);
      _selectedIds = newIds;
    }
    notifyListeners();
  }

  void setOpacity(double nextOpacity) {
    _opacity = nextOpacity.clamp(0.12, 1.0);
    notifyListeners();
  }

  void setStabilizer(StrokeStabilizerLevel level) {
    _stabilizer = level;
    notifyListeners();
  }

  void setQuickShapeEnabled(bool value) {
    _quickShapeEnabled = value;
    notifyListeners();
  }

  void setDrawWithFinger(bool value) {
    _drawWithFinger = value;
    notifyListeners();
  }

  void setSelectedIds(Set<String> ids) {
    _selectedIds = Set.unmodifiable(ids);
    notifyListeners();
  }

  void commitStrokes(List<InkStroke> next) {
    _undo.add(_strokes);
    if (_undo.length > maxHistory) _undo.removeAt(0);
    _redo.clear();
    _strokes = List.unmodifiable(next);
    notifyListeners();
    onStrokesCommitted?.call(_strokes);
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_strokes);
    _strokes = _undo.removeLast();
    _selectedIds = const {};
    notifyListeners();
    onStrokesCommitted?.call(_strokes);
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_strokes);
    _strokes = _redo.removeLast();
    _selectedIds = const {};
    notifyListeners();
    onStrokesCommitted?.call(_strokes);
  }

  void deleteSelection() {
    if (_selectedIds.isEmpty) return;
    final remaining =
        _strokes.where((s) => !_selectedIds.contains(s.id)).toList();
    _selectedIds = const {};
    commitStrokes(remaining);
  }

  void duplicateSelection(Size pageBounds) {
    if (_selectedIds.isEmpty) return;
    final clones = <InkStroke>[];
    final newIds = <String>{};
    for (final s in _strokes) {
      if (!_selectedIds.contains(s.id)) continue;
      final copy = s.duplicated(pageBounds: pageBounds);
      clones.add(copy);
      newIds.add(copy.id);
    }
    if (clones.isNotEmpty) {
      commitStrokes([..._strokes, ...clones]);
      _selectedIds = newIds;
      notifyListeners();
    }
  }

  void clearAll() {
    if (_strokes.isEmpty) return;
    _selectedIds = const {};
    commitStrokes(const []);
  }

  /// Preenche com a cor e opacidade atuais a menor forma fechada que contém
  /// [tap]. O preenchimento é salvo como um traço vetorial (`tool == 'fill'`)
  /// inserido logo abaixo do contorno, mantendo o traço nítido por cima.
  /// Se a forma já estiver preenchida, atualiza a cor/opacidade no lugar.
  bool fillAt(Offset tap) {
    int? bestOutlineIdx;
    List<InkPoint>? bestLoop;
    double bestOutlineArea = double.infinity;

    for (var i = 0; i < _strokes.length; i++) {
      final s = _strokes[i];
      final loop = InkStroke.extractClosedLoop(s);
      if (loop == null) continue;
      final candidatePath = Path()
        ..moveTo(loop.first.position.dx, loop.first.position.dy);
      for (var k = 1; k < loop.length; k++) {
        candidatePath.lineTo(loop[k].position.dx, loop[k].position.dy);
      }
      candidatePath.close();
      if (!candidatePath.contains(tap)) continue;
      final b = candidatePath.getBounds();
      final area = b.width * b.height;
      if (area <= bestOutlineArea) {
        bestOutlineArea = area;
        bestOutlineIdx = i;
        bestLoop = loop;
      }
    }

    int? bestFillIdx;
    double bestFillArea = double.infinity;
    for (var i = 0; i < _strokes.length; i++) {
      final s = _strokes[i];
      if (!s.isFill || !s.geometry.contains(tap)) continue;
      final area = s.bounds.width * s.bounds.height;
      if (area <= bestFillArea) {
        bestFillArea = area;
        bestFillIdx = i;
      }
    }

    if (bestOutlineIdx != null && bestLoop != null) {
      final outlineFill = InkStroke(
        InkStroke.uuid.v4(),
        'fill',
        _color,
        1.0,
        bestLoop,
        opacity: _opacity,
      );
      final targetBounds = outlineFill.bounds;

      // Se já existe um preenchimento correspondente a este contorno, substitui.
      int? existingMatch;
      for (var i = _strokes.length - 1; i >= 0; i--) {
        final s = _strokes[i];
        if (!s.isFill) continue;
        final b = s.bounds;
        if ((b.left - targetBounds.left).abs() < 4 &&
            (b.top - targetBounds.top).abs() < 4 &&
            (b.width - targetBounds.width).abs() < 4 &&
            (b.height - targetBounds.height).abs() < 4) {
          existingMatch = i;
          break;
        }
      }

      final next = List<InkStroke>.of(_strokes);
      if (existingMatch != null) {
        next[existingMatch] = outlineFill;
      } else {
        next.insert(bestOutlineIdx, outlineFill);
      }
      _selectedIds = const {};
      commitStrokes(next);
      return true;
    }

    // Caso o contorno tenha sido apagado mas o preenchimento continue lá,
    // permite recolorir o preenchimento diretamente.
    if (bestFillIdx != null) {
      final prev = _strokes[bestFillIdx];
      final recolored = InkStroke(
        InkStroke.uuid.v4(),
        'fill',
        _color,
        prev.width,
        prev.points,
        opacity: _opacity,
      );
      final next = List<InkStroke>.of(_strokes);
      next[bestFillIdx] = recolored;
      _selectedIds = const {};
      commitStrokes(next);
      return true;
    }

    return false;
  }
}

/// Camada de tinta unificada sobre 100% da folha da nota.
///
/// - `BlendMode.multiply` no marca-texto sobre fundos claros (realça texto e
///   imagens sem encobrir o conteúdo abaixo).
/// - Baixa latência via `RepaintBoundary` + `ValueNotifier<int>` sem reconstruir
///   a árvore de widgets durante o movimento da caneta.
/// - Suporte completo a mesa digitalizadora/stylus (pressão, inclinação, ponta
///   borracha e rejeição de palma) + gestos Procreate no touch (toque com 2 dedos
///   desfaz, 3 dedos refaz; 2 dedos em arraste cedem o gesto ao zoom/pan).
class PageInkLayer extends StatefulWidget {
  const PageInkLayer({
    super.key,
    required this.controller,
    required this.mode,
    required this.pageWidth,
    required this.pageHeight,
    required this.isDarkBackground,
    this.listenerKey,
    this.preserveRulerTool = false,
    this.onRequestHeight,
    this.onQuickShapeMessage,
  });

  final PageInkController controller;
  final CanvasEditorMode mode;
  final double pageWidth;
  final double pageHeight;
  final bool isDarkBackground;
  final Key? listenerKey;
  final bool preserveRulerTool;
  final ValueChanged<double>? onRequestHeight;
  final ValueChanged<String>? onQuickShapeMessage;

  @override
  State<PageInkLayer> createState() => _PageInkLayerState();
}

class _PageInkLayerState extends State<PageInkLayer> {
  static const Duration _palmGraceWindow = Duration(milliseconds: 500);
  static const Duration _quickShapeHold = Duration(milliseconds: 450);

  final ValueNotifier<int> _liveTick = ValueNotifier<int>(0);

  int? _activePointer;
  bool _activePen = false;
  Duration? _lastPenTime;
  PageInkTool _gestureTool = PageInkTool.pen;

  // Rastreamento multi-toque para gestos Procreate (2 dedos = Undo, 3 = Redo)
  // e cancelamento de traço acidental quando o usuário faz pinça de zoom.
  final Map<int, Offset> _touchDownPositions = {};
  int _maxSimultaneousTouches = 0;
  bool _touchMovedSignificantly = false;
  DateTime? _touchGestureStarted;

  List<InkPoint> _draft = [];
  Path _livePath = Path();
  Offset _start = Offset.zero;
  Offset _last = Offset.zero;
  Offset _translation = Offset.zero;
  Offset? _hoverPos;
  bool _hoverEraser = false;
  bool _moving = false;
  final Set<String> _erasedStrokeIds = {};
  List<InkStroke>? _precisionWorkingStrokes;
  Rect? _marquee;
  Timer? _quickShapeTimer;
  bool _snappedQuickShape = false;

  PageInkController get _ctrl => widget.controller;
  Size get _bounds => Size(widget.pageWidth, widget.pageHeight);

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant PageInkLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    _quickShapeTimer?.cancel();
    _ctrl.removeListener(_onControllerChanged);
    _liveTick.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() => _liveTick.value++);
  }

  void _bumpLive() => _liveTick.value++;

  void _resetGesture() {
    _quickShapeTimer?.cancel();
    _quickShapeTimer = null;
    _activePointer = null;
    _activePen = false;
    _draft = [];
    _livePath = Path();
    _marquee = null;
    _translation = Offset.zero;
    _moving = false;
    _erasedStrokeIds.clear();
    _precisionWorkingStrokes = null;
    _snappedQuickShape = false;
    _bumpLive();
  }

  Rect? get _selectedBounds {
    Rect? box;
    for (final s in _ctrl.strokes.where((s) => _ctrl.selectedIds.contains(s.id))) {
      box = box == null ? s.bounds : box.expandToInclude(s.bounds);
    }
    return box;
  }

  Offset _clampPos(Offset local) => Offset(
        local.dx.clamp(0.0, widget.pageWidth),
        local.dy.clamp(0.0, widget.pageHeight),
      );

  InkPoint _samplePoint(PointerEvent e) => PenInput.sample(
        e,
        _clampPos(e.localPosition),
        View.of(context).devicePixelRatio,
      ).point;

  void _scheduleQuickShape() {
    _quickShapeTimer?.cancel();
    if (!_ctrl.quickShapeEnabled ||
        _snappedQuickShape ||
        !_gestureTool.isBrush ||
        _draft.length < 6) {
      return;
    }
    _quickShapeTimer = Timer(_quickShapeHold, () {
      if (!mounted || _activePointer == null) return;
      final recognized = QuickShapeRecognizer.recognize(_draft);
      if (recognized == null) return;
      _snappedQuickShape = true;
      _draft = recognized;
      _rebuildLivePath();
      _bumpLive();
      widget.onQuickShapeMessage?.call('Forma ajustada automaticamente');
    });
  }

  void _rebuildLivePath() {
    _livePath = Path();
    for (var i = 0; i < _draft.length; i++) {
      InkStroke.append(
        _livePath,
        i == 0 ? null : _draft[i - 1],
        _draft[i],
        _ctrl.width,
        _gestureTool == PageInkTool.marker,
        tool: _gestureTool.storageKey,
      );
    }
  }

  void _onHover(PointerHoverEvent e) {
    final pos = _clampPos(e.localPosition);
    final input =
        PenInput.sample(e, pos, View.of(context).devicePixelRatio);
    if (input.pen) _lastPenTime = e.timeStamp;
    _hoverPos = pos;
    _hoverEraser = input.eraser || _ctrl.tool.isEraser;
    _bumpLive();
  }

  void _onPointerDown(PointerDownEvent e) {
    // Rastreia múltiplos dedos no modo Desenho para gestos Procreate e pinça.
    if (e.kind == PointerDeviceKind.touch &&
        widget.mode == CanvasEditorMode.draw) {
      if (_touchDownPositions.isEmpty) {
        _touchGestureStarted = DateTime.now();
        _maxSimultaneousTouches = 0;
        _touchMovedSignificantly = false;
      }
      _touchDownPositions[e.pointer] = e.localPosition;
      if (_touchDownPositions.length > _maxSimultaneousTouches) {
        _maxSimultaneousTouches = _touchDownPositions.length;
      }
      // 2+ dedos: aborta desenho acidental para liberar zoom/pinça ou gesto de undo.
      if (_touchDownPositions.length >= 2) {
        if (_activePointer != null && !_activePen) {
          setState(_resetGesture);
        }
        return;
      }
    }

    final input = PenInput.sample(
      e,
      _clampPos(e.localPosition),
      View.of(context).devicePixelRatio,
    );

    if (input.pen) {
      _lastPenTime = e.timeStamp;
      if (_activePointer != null && !_activePen) _resetGesture();
    } else if (widget.mode != CanvasEditorMode.draw) {
      // Fora do modo Desenho, apenas stylus/mesa digitalizadora escreve direto.
      return;
    } else if (e.kind == PointerDeviceKind.touch) {
      if (PenInput.isLikelyPalm(e)) return;
      if (!_ctrl.drawWithFinger ||
          (_lastPenTime != null &&
              (e.timeStamp - _lastPenTime!) < _palmGraceWindow)) {
        return;
      }
    } else if (e.kind != PointerDeviceKind.mouse ||
        e.buttons != kPrimaryMouseButton) {
      return;
    }

    if (_activePointer != null) return;

    final effectiveTool = input.eraser
        ? PageInkTool.eraserStroke
        : (widget.mode != CanvasEditorMode.draw &&
                !_ctrl.tool.isBrush &&
                !_ctrl.tool.isEraser &&
                _ctrl.tool != PageInkTool.fill
            ? PageInkTool.pen
            : _ctrl.tool);

    if (effectiveTool == PageInkTool.fill) {
      final filled = _ctrl.fillAt(input.point.position);
      if (!filled) {
        widget.onQuickShapeMessage?.call(
          'Toque dentro de uma forma fechada para preencher',
        );
      }
      return;
    }

    setState(() {
      _activePointer = e.pointer;
      _activePen = input.pen;
      _gestureTool = effectiveTool;
      _start = _last = input.point.position;
      _hoverPos = _start;
      _hoverEraser = _gestureTool.isEraser;
      _snappedQuickShape = false;

      if (_gestureTool == PageInkTool.select) {
        _moving = _selectedBounds?.inflate(8).contains(_start) ?? false;
        if (!_moving) {
          _ctrl.setSelectedIds(const {});
          _marquee = Rect.fromPoints(_start, _start);
        }
      } else if (_gestureTool == PageInkTool.eraserStroke) {
        _ctrl.setSelectedIds(const {});
        _eraseStrokeSegment(_start, _start);
      } else if (_gestureTool == PageInkTool.eraserPrecision) {
        _ctrl.setSelectedIds(const {});
        _precisionWorkingStrokes = List<InkStroke>.of(_ctrl.strokes);
        _erasePrecisionSegment(_start, _start);
      } else {
        _ctrl.setSelectedIds(const {});
        _draft = [input.point];
        _livePath = Path();
        InkStroke.append(
          _livePath,
          null,
          input.point,
          _ctrl.width,
          _gestureTool == PageInkTool.marker,
          tool: _gestureTool.storageKey,
        );
      }
      _bumpLive();
    });
  }

  bool _eraseStrokeSegment(Offset a, Offset b) {
    final before = _erasedStrokeIds.length;
    for (final s in _ctrl.strokes) {
      if (!_erasedStrokeIds.contains(s.id) && s.touches(a, b, 9.0)) {
        _erasedStrokeIds.add(s.id);
      }
    }
    return _erasedStrokeIds.length != before;
  }

  bool _erasePrecisionSegment(Offset a, Offset b) {
    final current = _precisionWorkingStrokes;
    if (current == null) return false;
    var changed = false;
    final next = <InkStroke>[];
    final radius = math.max(8.0, _ctrl.width * 1.4);
    for (final s in current) {
      final split = s.erasePointsNear(a, b, radius);
      if (split.length != 1 || !identical(split.first, s)) {
        changed = true;
      }
      next.addAll(split);
    }
    if (changed) {
      _precisionWorkingStrokes = next;
    }
    return changed;
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (e.kind == PointerDeviceKind.touch &&
        _touchDownPositions.containsKey(e.pointer)) {
      if ((e.localPosition - _touchDownPositions[e.pointer]!).distance > 18) {
        _touchMovedSignificantly = true;
      }
    }
    if (e.pointer != _activePointer) return;
    if (_activePen) _lastPenTime = e.timeStamp;

    final raw = _samplePoint(e);
    final pos = raw.position;
    _hoverPos = pos;

    var needsRebuild = false;
    if (_gestureTool == PageInkTool.eraserStroke) {
      needsRebuild = _eraseStrokeSegment(_last, pos);
    } else if (_gestureTool == PageInkTool.eraserPrecision) {
      needsRebuild = _erasePrecisionSegment(_last, pos);
    } else if (_gestureTool == PageInkTool.select) {
      if (_moving) {
        final box = _selectedBounds!;
        _translation = Offset(
          (pos.dx - _start.dx).clamp(
            math.min(0.0, -box.left),
            math.max(0.0, widget.pageWidth - box.right),
          ),
          (pos.dy - _start.dy).clamp(
            math.min(0.0, -box.top),
            math.max(0.0, widget.pageHeight - box.bottom),
          ),
        );
      } else {
        _marquee = Rect.fromPoints(_start, pos);
      }
    } else if (_gestureTool == PageInkTool.ruler) {
      final snappedPos = InkStroke.snapRulerEnd(
        _draft.first.position,
        pos,
        forceSnap: HardwareKeyboard.instance.isShiftPressed,
        pageBounds: _bounds,
      );
      final snappedPt = InkPoint(
        snappedPos,
        raw.pressure,
        raw.tilt,
        raw.orientation,
      );
      _draft = [_draft.first, snappedPt];
      _rebuildLivePath();
    } else if ((pos - _last).distanceSquared > 0.25) {
      if (_snappedQuickShape) {
        _quickShapeTimer?.cancel();
      } else {
        final stabilized = StrokeStabilizer(_ctrl.stabilizer)
            .smooth(_draft.isEmpty ? null : _draft.last, raw);
        InkStroke.append(
          _livePath,
          _draft.last,
          stabilized,
          _ctrl.width,
          _gestureTool == PageInkTool.marker,
          tool: _gestureTool.storageKey,
        );
        _draft.add(stabilized);
        _scheduleQuickShape();
      }
    }

    _last = pos;
    if (needsRebuild) {
      setState(_bumpLive);
    } else {
      _bumpLive();
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    if (e.kind == PointerDeviceKind.touch &&
        _touchDownPositions.containsKey(e.pointer)) {
      _touchDownPositions.remove(e.pointer);
      if (_touchDownPositions.isEmpty && _touchGestureStarted != null) {
        final elapsed = DateTime.now().difference(_touchGestureStarted!);
        if (!_touchMovedSignificantly &&
            elapsed < const Duration(milliseconds: 320)) {
          if (_maxSimultaneousTouches == 2 && _ctrl.canUndo) {
            _ctrl.undo();
            widget.onQuickShapeMessage?.call('Desfeito (2 dedos)');
          } else if (_maxSimultaneousTouches == 3 && _ctrl.canRedo) {
            _ctrl.redo();
            widget.onQuickShapeMessage?.call('Refeito (3 dedos)');
          }
        }
        _maxSimultaneousTouches = 0;
        _touchGestureStarted = null;
      }
    }

    if (e.pointer != _activePointer) return;
    if (_activePen) _lastPenTime = e.timeStamp;
    _quickShapeTimer?.cancel();

    setState(() {
      if (_gestureTool == PageInkTool.eraserStroke) {
        if (_erasedStrokeIds.isNotEmpty) {
          _ctrl.commitStrokes(
            _ctrl.strokes
                .where((s) => !_erasedStrokeIds.contains(s.id))
                .toList(),
          );
        }
      } else if (_gestureTool == PageInkTool.eraserPrecision) {
        final next = _precisionWorkingStrokes;
        if (next != null &&
            (next.length != _ctrl.strokes.length ||
                !_sameStrokeList(next, _ctrl.strokes))) {
          _ctrl.commitStrokes(next);
        }
      } else if (_gestureTool == PageInkTool.select) {
        if (_moving && _translation != Offset.zero) {
          final ids = <String>{};
          final moved = _ctrl.strokes.map((s) {
            if (!_ctrl.selectedIds.contains(s.id)) return s;
            final next = s.moved(_translation);
            ids.add(next.id);
            return next;
          }).toList();
          _ctrl.commitStrokes(moved);
          _ctrl.setSelectedIds(ids);
        } else if (!_moving) {
          if ((_last - _start).distance < 6) {
            final hit = _ctrl.strokes.reversed
                .where((s) => s.touches(_last, _last, 8))
                .firstOrNull;
            _ctrl.setSelectedIds({if (hit != null) hit.id});
          } else if (_marquee != null) {
            _ctrl.setSelectedIds({
              for (final s in _ctrl.strokes)
                if (s.intersects(_marquee!)) s.id,
            });
          }
        }
      } else if (_draft.isNotEmpty) {
        final toolKey = _gestureTool == PageInkTool.ruler
            ? (widget.preserveRulerTool ? 'ruler' : 'pen')
            : _gestureTool.storageKey;
        final created = InkStroke(
          InkStroke.uuid.v4(),
          toolKey,
          _ctrl.color,
          _ctrl.width,
          _draft,
          opacity: _ctrl.opacity,
        );
        _ctrl.commitStrokes([..._ctrl.strokes, created]);
        if (created.bounds.bottom + 140 > widget.pageHeight) {
          widget.onRequestHeight?.call(created.bounds.bottom + 320);
        }
      }
      _resetGesture();
    });
  }

  bool _sameStrokeList(List<InkStroke> a, List<InkStroke> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  List<InkStroke> _visibleFixedStrokes() {
    final base = _precisionWorkingStrokes ?? _ctrl.strokes;
    if (_erasedStrokeIds.isEmpty && !_moving) return base;
    return base
        .where(
          (s) =>
              !_erasedStrokeIds.contains(s.id) &&
              !(_moving && _ctrl.selectedIds.contains(s.id)),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final drawMode = widget.mode == CanvasEditorMode.draw;
    final fixed = _visibleFixedStrokes();

    final canvasStack = Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: UnifiedInkStrokesPainter(
              strokes: fixed,
              isDarkBackground: widget.isDarkBackground,
            ),
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(
            painter: _UnifiedLiveInkPainter(
              repaint: _liveTick,
              state: this,
              isDarkBackground: widget.isDarkBackground,
            ),
          ),
        ),
      ],
    );

    if (!drawMode) {
      // No modo Texto/Objetos: tinta fica visível por cima de tudo sem roubar
      // mouse/dedo; apenas caneta stylus/mesa digitalizadora desenha direto!
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _onPointerUp,
        onPointerCancel: (e) {
          if (e.pointer == _activePointer) setState(_resetGesture);
        },
        child: IgnorePointer(child: canvasStack),
      );
    }

    return MouseRegion(
      cursor: _ctrl.tool == PageInkTool.select
          ? SystemMouseCursors.basic
          : SystemMouseCursors.precise,
      onExit: (_) {
        _hoverPos = null;
        _bumpLive();
      },
      child: Listener(
        key: widget.listenerKey ?? const ValueKey('unified-page-ink-input'),
        behavior: HitTestBehavior.opaque,
        onPointerHover: _onHover,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _onPointerUp,
        onPointerCancel: (e) {
          _touchDownPositions.remove(e.pointer);
          if (e.pointer == _activePointer) setState(_resetGesture);
        },
        child: canvasStack,
      ),
    );
  }
}

/// Pinta todos os traços finalizados da folha unificada com `BlendMode.multiply`
/// no marca-texto sobre fundos claros para preservar a nitidez do texto abaixo.
class UnifiedInkStrokesPainter extends CustomPainter {
  const UnifiedInkStrokesPainter({
    required this.strokes,
    required this.isDarkBackground,
  });

  final List<InkStroke> strokes;
  final bool isDarkBackground;

  static void paintStroke(
    Canvas canvas,
    InkStroke s, {
    required bool isDarkBackground,
  }) {
    final paint = Paint()
      ..color = Color(s.argb).withValues(alpha: s.opacity)
      ..isAntiAlias = true;
    if ((s.marker || (s.isFill && s.opacity < 0.99)) && !isDarkBackground) {
      paint.blendMode = BlendMode.multiply;
    }
    canvas.drawPath(s.geometry, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      paintStroke(canvas, s, isDarkBackground: isDarkBackground);
    }
  }

  @override
  bool shouldRepaint(UnifiedInkStrokesPainter oldDelegate) =>
      oldDelegate.strokes != strokes ||
      oldDelegate.isDarkBackground != isDarkBackground;
}

class _UnifiedLiveInkPainter extends CustomPainter {
  _UnifiedLiveInkPainter({
    required Listenable repaint,
    required this.state,
    required this.isDarkBackground,
  }) : super(repaint: repaint);

  final _PageInkLayerState state;
  final bool isDarkBackground;

  @override
  void paint(Canvas canvas, Size size) {
    final ctrl = state._ctrl;

    // 1. Traço em andamento
    if (state._draft.isNotEmpty) {
      final isMarker = state._gestureTool == PageInkTool.marker;
      final paint = Paint()
        ..color = Color(ctrl.color).withValues(alpha: ctrl.opacity)
        ..isAntiAlias = true;
      if (isMarker && !isDarkBackground) {
        paint.blendMode = BlendMode.multiply;
      }
      canvas.drawPath(state._livePath, paint);
    }

    // 2. Guia visual da régua + ângulo em graus
    if (state._activePointer != null &&
        state._gestureTool == PageInkTool.ruler &&
        state._draft.length == 2) {
      final a = state._draft.first.position;
      final b = state._draft.last.position;
      final diff = b - a;
      final degrees =
          ((math.atan2(diff.dy, diff.dx) * 180 / math.pi).round() % 360 + 360) %
              360;
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = const Color(0x772563EB)
          ..strokeWidth = 1.2,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '$degrees°',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFF1D4ED8),
            backgroundColor: Color(0xDDFFFFFF),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, b + const Offset(8, -18));
    }

    // 3. Seleção de traços (retângulo + prévia do movimento)
    if (state._marquee != null) {
      canvas.drawRect(
        state._marquee!,
        Paint()..color = const Color(0x282563EB),
      );
    }

    final selection = state._selectedBounds;
    if (selection != null) {
      canvas.save();
      canvas.translate(state._translation.dx, state._translation.dy);
      if (state._moving) {
        for (final s in ctrl.strokes) {
          if (ctrl.selectedIds.contains(s.id)) {
            UnifiedInkStrokesPainter.paintStroke(
              canvas,
              s,
              isDarkBackground: isDarkBackground,
            );
          }
        }
      }
      canvas.drawRect(
        selection.inflate(6),
        Paint()
          ..color = const Color(0xFF2563EB)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      canvas.restore();
    }

    // 4. Cursor visual da caneta/borracha/balde em hover (mesa digitalizadora)
    final hover = state._hoverPos;
    if (hover != null && state.widget.mode == CanvasEditorMode.draw) {
      if (ctrl.tool == PageInkTool.fill) {
        canvas.drawCircle(
          hover,
          6.0,
          Paint()..color = Color(ctrl.color).withValues(alpha: 0.45),
        );
        canvas.drawCircle(
          hover,
          6.0,
          Paint()
            ..color = Color(ctrl.color)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      } else {
        final radius = state._hoverEraser
            ? math.max(8.0, ctrl.width * 1.4)
            : math.max(2.5, ctrl.width * 0.55);
        canvas.drawCircle(
          hover,
          radius,
          Paint()
            ..color = state._hoverEraser
                ? const Color(0xAAEF4444)
                : Color(ctrl.color).withValues(alpha: 0.65)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_UnifiedLiveInkPainter oldDelegate) =>
      oldDelegate.isDarkBackground != isDarkBackground;
}
