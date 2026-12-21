import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        PointerDeviceKind,
        PointerScrollEvent,
        kMiddleMouseButton,
        kPrimaryMouseButton,
        kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../domain/ink_stroke.dart';
import '../../domain/note_page_config.dart';
import '../canvas/ink_floating_toolbar.dart';
import '../canvas/page_ink_layer.dart';
import 'drawing_background_picker.dart';
import 'drawing_text_box_layer.dart';

/// Tela cheia de desenho unificada com o mesmo motor completo do modo
/// "Desenhar sobre a folha" (pincéis, tinteiro, lápis, marca-texto, balde
/// vetorial, borrachas de traço e precisão, seleção, régua, estabilizador,
/// formas inteligentes, opacidade, paleta, papel e cor de fundo livre).
class DrawingPad extends StatefulWidget {
  const DrawingPad({
    super.key,
    required this.initial,
    required this.onChanged,
    this.initialPaper = DrawingPaperStyle.blank,
    this.onPaperChanged,
    this.initialBackgroundColorArgb = 0xFFFFFFFF,
    this.onBackgroundColorChanged,
    this.initialHasShadow = false,
    this.onHasShadowChanged,
    this.initialHasBorder = true,
    this.onHasBorderChanged,
    this.initialBorderColorArgb = 0xFFCBD5E1,
    this.onBorderColorChanged,
    this.initialBorderWidth = 1.5,
    this.onBorderWidthChanged,
    this.sheetIsDark = false,
    this.initialTextBoxes = const [],
    this.onTextBoxesChanged,
    this.initialDrawWithFinger = false,
  });

  final List<InkStroke> initial;
  final ValueChanged<List<InkStroke>> onChanged;
  final DrawingPaperStyle initialPaper;
  final ValueChanged<DrawingPaperStyle>? onPaperChanged;
  final int initialBackgroundColorArgb;
  final ValueChanged<int>? onBackgroundColorChanged;
  final bool initialHasShadow;
  final ValueChanged<bool>? onHasShadowChanged;
  final bool initialHasBorder;
  final ValueChanged<bool>? onHasBorderChanged;
  final int initialBorderColorArgb;
  final ValueChanged<int>? onBorderColorChanged;
  final double initialBorderWidth;
  final ValueChanged<double>? onBorderWidthChanged;
  final bool sheetIsDark;
  final List<DrawingTextBox> initialTextBoxes;
  final ValueChanged<List<DrawingTextBox>>? onTextBoxesChanged;
  final bool initialDrawWithFinger;

  /// Determina se um fundo ARGB deve ser tratado como escuro, respeitando o
  /// tema da folha quando o fundo for transparente (`alpha < 128`).
  static bool isEffectivelyDark(int argb, {bool fallbackIsDark = false}) {
    final alpha = (argb >>> 24) & 0xFF;
    if (alpha < 128) return fallbackIsDark;
    return Color(argb | 0xFF000000).computeLuminance() < 0.42;
  }

  @override
  State<DrawingPad> createState() => _DrawingPadState();
}

class _DrawingPadState extends State<DrawingPad> with WidgetsBindingObserver {
  static const double _minPadZoom = 0.20;
  static const double _maxPadZoom = 4.0;
  static const Duration _stalePointerTimeout = Duration(seconds: 8);

  late final PageInkController _controller;
  late DrawingPaperStyle _paper = widget.initialPaper;
  late int _backgroundColorArgb = widget.initialBackgroundColorArgb;
  late bool _hasShadow = widget.initialHasShadow;
  late bool _hasBorder = widget.initialHasBorder;
  late int _borderColorArgb = widget.initialBorderColorArgb;
  late double _borderWidth = widget.initialBorderWidth.clamp(1.0, 6.0);
  late List<DrawingTextBox> _textBoxes =
      List.unmodifiable(widget.initialTextBoxes);
  String? _selectedTextBoxId;
  String? _editingTextBoxId;

  final FocusNode _padFocusNode = FocusNode(debugLabel: 'drawing-pad-focus');
  final GlobalKey _viewportKey = GlobalKey(debugLabel: 'drawing-pad-viewport');
  final TransformationController _viewCtrl = TransformationController();
  double _zoomScale = 1.0;
  Size _lastViewport = const Size(800, 500);

  bool _panningWithMouse = false;
  int? _mousePanPointer;
  Offset _mousePanLastGlobal = Offset.zero;
  bool _spacePressed = false;

  final Set<int> _activeTouchPointers = {};
  final Map<int, Duration> _activeTouchLastSeen = {};
  final Set<int> _activePenPointers = {};
  bool _lastCanPan = false;
  bool _lastCanScale = false;

  bool get _canScale =>
      _activeTouchPointers.length >= 2 && _activePenPointers.isEmpty;

  bool get _canPan =>
      _canScale ||
      ((_zoomScale - 1.0).abs() > 0.01 &&
          !_controller.drawWithFinger &&
          _activeTouchPointers.length == 1 &&
          _activePenPointers.isEmpty);

  void _syncCanPan() {
    final nextPan = _canPan;
    final nextScale = _canScale;
    if ((nextPan != _lastCanPan || nextScale != _lastCanScale) && mounted) {
      setState(() {
        _lastCanPan = nextPan;
        _lastCanScale = nextScale;
      });
    }
  }

  void _requestPadFocus() {
    if (!mounted || _editingTextBoxId != null) return;
    if (!_padFocusNode.hasFocus) {
      _padFocusNode.requestFocus();
    }
  }

  void _clearTrackedPointers() {
    _activeTouchPointers.clear();
    _activeTouchLastSeen.clear();
    _activePenPointers.clear();
    _panningWithMouse = false;
    _mousePanPointer = null;
    _syncCanPan();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = PageInkController(
      initialStrokes: widget.initial,
      drawWithFinger: widget.initialDrawWithFinger,
    )..onStrokesCommitted = (next) => widget.onChanged(next);
    _controller.addListener(_onControllerChangedForFocus);
    _viewCtrl.addListener(_onZoomChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestPadFocus());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _clearTrackedPointers();
    }
  }

  void _onControllerChangedForFocus() {
    if (_editingTextBoxId == null && mounted && !_padFocusNode.hasFocus) {
      // Não rouba foco se algum diálogo/input modal estiver aberto.
      final route = ModalRoute.of(context);
      if (route?.isCurrent == true) {
        _requestPadFocus();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onControllerChangedForFocus);
    _viewCtrl.removeListener(_onZoomChanged);
    _viewCtrl.dispose();
    _padFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  static double _scale2D(Matrix4 m) => math.sqrt(
        m.storage[0] * m.storage[0] + m.storage[1] * m.storage[1],
      );

  void _onZoomChanged() {
    final s = _scale2D(_viewCtrl.value);
    if ((s - _zoomScale).abs() > 0.01 && mounted) {
      setState(() => _zoomScale = s);
    }
  }

  void _setPadZoom(
    double targetScale,
    Size viewport, {
    Offset? focalPointInViewport,
  }) {
    final clamped = targetScale.clamp(_minPadZoom, _maxPadZoom).toDouble();
    if ((clamped - 1.0).abs() < 0.001 && focalPointInViewport == null) {
      _resetPadZoom();
      return;
    }
    final oldScale = math.max(_minPadZoom, _scale2D(_viewCtrl.value));
    final tx = _viewCtrl.value.getTranslation();
    final cx = focalPointInViewport?.dx ?? viewport.width / 2.0;
    final cy = focalPointInViewport?.dy ?? viewport.height / 2.0;
    final sceneX = (cx - tx.x) / oldScale;
    final sceneY = (cy - tx.y) / oldScale;
    final nextX = cx - sceneX * clamped;
    final nextY = cy - sceneY * clamped;
    _viewCtrl.value = Matrix4.identity()
      ..translateByDouble(nextX, nextY, 0.0, 1.0)
      ..scaleByDouble(clamped, clamped, clamped, 1.0);
    if (mounted) {
      setState(() => _zoomScale = clamped);
    }
  }

  void _translatePadBy(Offset delta) {
    final m = _viewCtrl.value.clone();
    final t = m.getTranslation();
    m.setTranslationRaw(t.x + delta.dx, t.y + delta.dy, 0.0);
    _viewCtrl.value = m;
  }

  void _handleScrollSignal(PointerScrollEvent signal, Size viewport) {
    final ctrlOrMeta = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (ctrlOrMeta) {
      final box =
          _viewportKey.currentContext?.findRenderObject() as RenderBox?;
      final focal = box != null && box.hasSize
          ? box.globalToLocal(signal.position)
          : Offset(viewport.width / 2.0, viewport.height / 2.0);
      final factor = signal.scrollDelta.dy < 0 ? 1.12 : 1 / 1.12;
      _setPadZoom(_zoomScale * factor, viewport, focalPointInViewport: focal);
      return;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final dx = shift ? -signal.scrollDelta.dy : -signal.scrollDelta.dx;
    final dy = shift ? 0.0 : -signal.scrollDelta.dy;
    _translatePadBy(Offset(dx, dy));
  }

  void _resetPadZoom() {
    _viewCtrl.value = Matrix4.identity();
    if (mounted) {
      setState(() => _zoomScale = 1.0);
    }
  }

  Future<void> _openBackgroundPicker() async {
    _clearTrackedPointers();
    await showDrawingBackgroundSheet(
      context,
      currentPaper: _paper,
      currentColorArgb: _backgroundColorArgb,
      currentHasShadow: _hasShadow,
      currentHasBorder: _hasBorder,
      currentBorderColorArgb: _borderColorArgb,
      currentBorderWidth: _borderWidth,
      onPaperChanged: (style) {
        if (mounted) setState(() => _paper = style);
        widget.onPaperChanged?.call(style);
      },
      onColorChanged: (argb) {
        if (mounted) setState(() => _backgroundColorArgb = argb);
        widget.onBackgroundColorChanged?.call(argb);
      },
      onHasShadowChanged: (v) {
        if (mounted) setState(() => _hasShadow = v);
        widget.onHasShadowChanged?.call(v);
      },
      onHasBorderChanged: (v) {
        if (mounted) setState(() => _hasBorder = v);
        widget.onHasBorderChanged?.call(v);
      },
      onBorderColorChanged: (argb) {
        if (mounted) setState(() => _borderColorArgb = argb);
        widget.onBorderColorChanged?.call(argb);
      },
      onBorderWidthChanged: (w) {
        if (mounted) setState(() => _borderWidth = w);
        widget.onBorderWidthChanged?.call(w);
      },
    );
    _requestPadFocus();
  }

  void _commitTextBoxes(List<DrawingTextBox> next) {
    final frozen = List<DrawingTextBox>.unmodifiable(next);
    if (mounted) {
      setState(() => _textBoxes = frozen);
    } else {
      _textBoxes = frozen;
    }
    widget.onTextBoxesChanged?.call(
      frozen.where((b) => b.text.trim().isNotEmpty).toList(growable: false),
    );
  }

  void _addTextBox() {
    _clearTrackedPointers();
    _finishEditingTextBox();
    final isDarkBg = DrawingPad.isEffectivelyDark(
      _backgroundColorArgb,
      fallbackIsDark: widget.sheetIsDark,
    );
    final cascade = (_textBoxes.length % 6) * 28.0;
    final created = DrawingTextBox(
      id: InkStroke.uuid.v4(),
      text: '',
      x: (120.0 + cascade).clamp(0.0, inkPage.width - 280.0).toDouble(),
      y: (120.0 + cascade).clamp(0.0, inkPage.height - 120.0).toDouble(),
      colorArgb: isDarkBg ? 0xFFFFFFFF : 0xFF1D2535,
    );
    _commitTextBoxes([..._textBoxes, created]);
    setState(() {
      _selectedTextBoxId = created.id;
      _editingTextBoxId = created.id;
    });
  }

  void _startEditingTextBox(String id) {
    if (_editingTextBoxId != null && _editingTextBoxId != id) {
      _finishEditingTextBox();
    }
    if (!mounted) return;
    setState(() {
      _selectedTextBoxId = id;
      _editingTextBoxId = id;
    });
  }

  void _finishEditingTextBox({bool clearSelection = false}) {
    final editingId = _editingTextBoxId;
    if (editingId == null) {
      if (clearSelection && _selectedTextBoxId != null && mounted) {
        setState(() => _selectedTextBoxId = null);
      }
      return;
    }

    final idx = _textBoxes.indexWhere((b) => b.id == editingId);
    List<DrawingTextBox>? updated;
    var removedEdited = false;
    if (idx != -1) {
      final current = _textBoxes[idx];
      if (current.text.trim().isEmpty) {
        updated = _textBoxes.where((b) => b.id != editingId).toList();
        removedEdited = true;
      } else {
        final trimmed = current.text.trimRight();
        if (trimmed != current.text) {
          updated = [
            for (final item in _textBoxes)
              if (item.id == editingId) item.copyWith(text: trimmed) else item,
          ];
        }
      }
    }

    _editingTextBoxId = null;
    if (clearSelection || removedEdited) {
      if (clearSelection || _selectedTextBoxId == editingId) {
        _selectedTextBoxId = null;
      }
    }

    if (updated != null) {
      _commitTextBoxes(updated);
    } else if (mounted) {
      setState(() {});
    }

    _requestPadFocus();
  }

  void _duplicateTextBox(DrawingTextBox box) {
    final sourceId = box.id;
    _finishEditingTextBox();
    final source =
        _textBoxes.where((b) => b.id == sourceId).firstOrNull ?? box;
    if (source.text.trim().isEmpty) return;
    final copy = source.copyWith(
      id: InkStroke.uuid.v4(),
      x: (source.x + 28.0).clamp(0.0, inkPage.width - 40.0).toDouble(),
      y: (source.y + 28.0).clamp(0.0, inkPage.height - 24.0).toDouble(),
    );
    _commitTextBoxes([..._textBoxes, copy]);
    setState(() => _selectedTextBoxId = copy.id);
  }

  void _deleteTextBox(String id) {
    if (_editingTextBoxId == id) {
      _editingTextBoxId = null;
    }
    if (_selectedTextBoxId == id) {
      _selectedTextBoxId = null;
    }
    _commitTextBoxes(_textBoxes.where((b) => b.id != id).toList());
  }

  Future<void> _confirmClear() async {
    _clearTrackedPointers();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Limpar desenhos?'),
        content: const Text(
          'Remove todos os traços e caixas de texto deste desenho (você ainda poderá desfazer os traços).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Limpar'),
          ),
        ],
      ),
    );
    if (ok == true) {
      _controller.clearAll();
      if (_textBoxes.isNotEmpty) {
        _editingTextBoxId = null;
        _selectedTextBoxId = null;
        _commitTextBoxes(const []);
      }
    }
  }

  void _trackPointerDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.touch) {
      final stale = <int>[];
      for (final id in _activeTouchPointers) {
        final seen = _activeTouchLastSeen[id];
        if (seen == null || (e.timeStamp - seen) > _stalePointerTimeout) {
          stale.add(id);
        }
      }
      for (final id in stale) {
        _activeTouchPointers.remove(id);
        _activeTouchLastSeen.remove(id);
      }
      _activeTouchPointers.add(e.pointer);
      _activeTouchLastSeen[e.pointer] = e.timeStamp;
      _syncCanPan();
    } else if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      _activePenPointers.add(e.pointer);
      _syncCanPan();
    } else if (e.kind == PointerDeviceKind.mouse) {
      final isRight = (e.buttons & kSecondaryMouseButton) != 0;
      final isMiddle = (e.buttons & kMiddleMouseButton) != 0;
      final isSpaceLeft = _spacePressed && (e.buttons & kPrimaryMouseButton) != 0;
      if (isRight || isMiddle || isSpaceLeft) {
        setState(() {
          _panningWithMouse = true;
          _mousePanPointer = e.pointer;
          _mousePanLastGlobal = e.position;
        });
      }
      if (_editingTextBoxId == null) {
        _requestPadFocus();
      }
    }
  }

  void _trackPointerMove(PointerMoveEvent e) {
    if (e.kind == PointerDeviceKind.touch &&
        _activeTouchPointers.contains(e.pointer)) {
      _activeTouchLastSeen[e.pointer] = e.timeStamp;
    } else if (_panningWithMouse && e.pointer == _mousePanPointer) {
      final delta = e.position - _mousePanLastGlobal;
      _mousePanLastGlobal = e.position;
      _translatePadBy(delta);
    }
  }

  void _trackPointerEnd(PointerEvent e) {
    if (e.kind == PointerDeviceKind.touch) {
      _activeTouchPointers.remove(e.pointer);
      _activeTouchLastSeen.remove(e.pointer);
      _syncCanPan();
    } else if (e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus) {
      _activePenPointers.remove(e.pointer);
      _syncCanPan();
    } else if (_panningWithMouse && e.pointer == _mousePanPointer) {
      setState(() {
        _panningWithMouse = false;
        _mousePanPointer = null;
      });
    }
  }

  KeyEventResult _handlePadKeyEvent(FocusNode node, KeyEvent event) {
    if (_editingTextBoxId != null) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.space) {
      final pressed = event is KeyDownEvent || event is KeyRepeatEvent;
      if (_spacePressed != pressed && mounted) {
        setState(() => _spacePressed = pressed);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCompact = Breakpoints.isCompact(context);
    final isDarkBg = DrawingPad.isEffectivelyDark(
      _backgroundColorArgb,
      fallbackIsDark: widget.sheetIsDark,
    );
    final isTranslucent = ((_backgroundColorArgb >>> 24) & 0xFF) < 255;
    final isEditingText = _editingTextBoxId != null;

    return CallbackShortcuts(
      bindings: {
        if (!isEditingText) ...{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
              _controller.undo,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
              _controller.undo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true):
              _controller.redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): _controller.redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: true,
            shift: true,
          ): _controller.redo,
          const SingleActivator(LogicalKeyboardKey.keyD, control: true): () {
            final sel = _selectedTextBoxId;
            if (sel != null) {
              final box = _textBoxes.where((b) => b.id == sel).firstOrNull;
              if (box != null) _duplicateTextBox(box);
            } else {
              _controller.duplicateSelection(inkPage);
            }
          },
          const SingleActivator(LogicalKeyboardKey.keyD, meta: true): () {
            final sel = _selectedTextBoxId;
            if (sel != null) {
              final box = _textBoxes.where((b) => b.id == sel).firstOrNull;
              if (box != null) _duplicateTextBox(box);
            } else {
              _controller.duplicateSelection(inkPage);
            }
          },
          const SingleActivator(LogicalKeyboardKey.keyX): _addTextBox,
          const SingleActivator(LogicalKeyboardKey.keyP): () =>
              _controller.setTool(PageInkTool.pen),
          const SingleActivator(LogicalKeyboardKey.keyT): () =>
              _controller.setTool(PageInkTool.fountain),
          const SingleActivator(LogicalKeyboardKey.keyL): () =>
              _controller.setTool(PageInkTool.pencil),
          const SingleActivator(LogicalKeyboardKey.keyM): () =>
              _controller.setTool(PageInkTool.marker),
          const SingleActivator(LogicalKeyboardKey.keyG): () =>
              _controller.setTool(PageInkTool.fill),
          const SingleActivator(LogicalKeyboardKey.keyE): () =>
              _controller.setTool(
                _controller.tool == PageInkTool.eraserStroke
                    ? PageInkTool.eraserPrecision
                    : PageInkTool.eraserStroke,
              ),
          const SingleActivator(LogicalKeyboardKey.keyS): () =>
              _controller.setTool(PageInkTool.select),
          const SingleActivator(LogicalKeyboardKey.keyR): () =>
              _controller.setTool(PageInkTool.ruler),
          const SingleActivator(LogicalKeyboardKey.bracketLeft): () =>
              _controller.setWidth(_controller.width - 1.5),
          const SingleActivator(LogicalKeyboardKey.bracketRight): () =>
              _controller.setWidth(_controller.width + 1.5),
          const SingleActivator(LogicalKeyboardKey.delete): () {
            final sel = _selectedTextBoxId;
            if (sel != null) {
              _deleteTextBox(sel);
            } else {
              _controller.deleteSelection();
            }
          },
          const SingleActivator(LogicalKeyboardKey.backspace): () {
            final sel = _selectedTextBoxId;
            if (sel != null) {
              _deleteTextBox(sel);
            } else {
              _controller.deleteSelection();
            }
          },
          const SingleActivator(LogicalKeyboardKey.equal, control: true): () =>
              _setPadZoom(_zoomScale * 1.25, _lastViewport),
          const SingleActivator(LogicalKeyboardKey.minus, control: true): () =>
              _setPadZoom(_zoomScale / 1.25, _lastViewport),
          const SingleActivator(LogicalKeyboardKey.digit0, control: true):
              _resetPadZoom,
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_editingTextBoxId != null) {
            _finishEditingTextBox();
          } else if (_selectedTextBoxId != null) {
            setState(() => _selectedTextBoxId = null);
          } else if (_controller.selectedIds.isNotEmpty) {
            _controller.setSelectedIds(const {});
          } else {
            Navigator.of(context).pop();
          }
        },
      },
      child: Focus(
        focusNode: _padFocusNode,
        autofocus: true,
        canRequestFocus: true,
        onKeyEvent: _handlePadKeyEvent,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                // Cabeçalho unificado
                Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    border: Border(
                      bottom: BorderSide(
                        color: theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                  child: ListenableBuilder(
                    listenable: _controller,
                    builder: (_, __) => Row(
                      children: [
                        IconButton(
                          tooltip: 'Voltar à nota',
                          icon: const Icon(Icons.arrow_back),
                          onPressed: () {
                            _finishEditingTextBox();
                            Navigator.of(context).pop();
                          },
                        ),
                        Expanded(
                          child: Text(
                            'Desenho',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (!isCompact) ...[
                          FilterChip(
                            label: const Text('Desenhar com o dedo'),
                            selected: _controller.drawWithFinger,
                            visualDensity: VisualDensity.compact,
                            onSelected: _controller.setDrawWithFinger,
                          ),
                          const SizedBox(width: 4),
                        ] else
                          IconButton(
                            tooltip: _controller.drawWithFinger
                                ? 'Desenhar com o dedo ativo'
                                : 'Somente caneta stylus',
                            isSelected: _controller.drawWithFinger,
                            style: _controller.drawWithFinger
                                ? IconButton.styleFrom(
                                    backgroundColor:
                                        theme.colorScheme.primaryContainer,
                                    foregroundColor:
                                        theme.colorScheme.onPrimaryContainer,
                                  )
                                : null,
                            icon: Icon(
                              _controller.drawWithFinger
                                  ? Icons.touch_app
                                  : Icons.do_not_touch_outlined,
                              size: 19,
                            ),
                            onPressed: () => _controller
                                .setDrawWithFinger(!_controller.drawWithFinger),
                          ),
                        IconButton(
                          tooltip: 'Adicionar caixa de texto',
                          onPressed: _addTextBox,
                          icon: const Icon(LucideIcons.type, size: 19),
                        ),
                        IconButton(
                          tooltip: 'Papel e cor de fundo',
                          onPressed: _openBackgroundPicker,
                          icon: const Icon(LucideIcons.palette, size: 19),
                        ),
                        IconButton(
                          tooltip: 'Limpar folha',
                          onPressed: _controller.strokes.isEmpty &&
                                  _textBoxes.isEmpty
                              ? null
                              : _confirmClear,
                          icon: const Icon(Icons.layers_clear_outlined),
                        ),
                      ],
                    ),
                  ),
                ),
                // Barra de pincéis completa (igual no Desktop e Mobile)
                InkFloatingToolbar(
                  controller: _controller,
                  isCompact: isCompact,
                  forceDesktopLayout: true,
                  showPaperButton: !isCompact,
                  pageBounds: inkPage,
                  onOpenPaperSettings: _openBackgroundPicker,
                ),
                // Área principal de desenho com zoom 20%–400%
                Expanded(
                  child: ColoredBox(
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: LayoutBuilder(
                      builder: (context, limits) {
                        final viewport =
                            Size(limits.maxWidth, limits.maxHeight);
                        _lastViewport = viewport;
                        final canPan = _canPan;
                        final canScale = _canScale;
                        _lastCanPan = canPan;
                        _lastCanScale = canScale;

                        return Stack(
                          key: _viewportKey,
                          children: [
                            Positioned.fill(
                              child: MouseRegion(
                                cursor: _panningWithMouse
                                    ? SystemMouseCursors.grabbing
                                    : (_spacePressed
                                        ? SystemMouseCursors.grab
                                        : MouseCursor.defer),
                                child: Listener(
                                  behavior: HitTestBehavior.translucent,
                                  onPointerDown: _trackPointerDown,
                                  onPointerMove: _trackPointerMove,
                                  onPointerUp: _trackPointerEnd,
                                  onPointerCancel: _trackPointerEnd,
                                  onPointerSignal: (signal) {
                                    if (signal is PointerScrollEvent) {
                                      GestureBinding
                                          .instance.pointerSignalResolver
                                          .register(
                                        signal,
                                        (_) => _handleScrollSignal(
                                          signal,
                                          viewport,
                                        ),
                                      );
                                    }
                                  },
                                  child: InteractiveViewer(
                                    transformationController: _viewCtrl,
                                    minScale: _minPadZoom,
                                    maxScale: _maxPadZoom,
                                    boundaryMargin:
                                        const EdgeInsets.all(double.infinity),
                                    panEnabled: canPan,
                                    scaleEnabled: canScale,
                                    child: SizedBox(
                                      width: viewport.width,
                                      height: viewport.height,
                                      child: Center(
                                        child: FittedBox(
                                          fit: BoxFit.contain,
                                          child: Container(
                                            width: inkPage.width,
                                            height: inkPage.height,
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: _hasBorder
                                                  ? Border.all(
                                                      color: Color(
                                                        _borderColorArgb,
                                                      ),
                                                      width: _borderWidth,
                                                    )
                                                  : null,
                                              boxShadow: _hasShadow
                                                  ? [
                                                      BoxShadow(
                                                        color: Colors.black
                                                            .withValues(
                                                          alpha: 0.24,
                                                        ),
                                                        blurRadius: 24,
                                                        spreadRadius: 2,
                                                        offset:
                                                            const Offset(0, 8),
                                                      ),
                                                    ]
                                                  : null,
                                            ),
                                            child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(9),
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  if (isTranslucent)
                                                    const RepaintBoundary(
                                                      child: CustomPaint(
                                                        painter:
                                                            CheckerboardPainter(
                                                          cellSize: 18,
                                                        ),
                                                      ),
                                                    ),
                                                  RepaintBoundary(
                                                    child: CustomPaint(
                                                      painter: InkPagePainter(
                                                        const [],
                                                        paper: _paper,
                                                        backgroundColorArgb:
                                                            _backgroundColorArgb,
                                                        fallbackIsDark:
                                                            widget.sheetIsDark,
                                                      ),
                                                    ),
                                                  ),
                                                  IgnorePointer(
                                                    ignoring: _spacePressed ||
                                                        _panningWithMouse,
                                                    child: Listener(
                                                      behavior: HitTestBehavior
                                                          .translucent,
                                                      onPointerDown: (e) {
                                                        if (_editingTextBoxId !=
                                                                null ||
                                                            _selectedTextBoxId !=
                                                                null) {
                                                          _finishEditingTextBox(
                                                            clearSelection:
                                                                true,
                                                          );
                                                        }
                                                        if (e.kind ==
                                                            PointerDeviceKind
                                                                .mouse) {
                                                          _requestPadFocus();
                                                        }
                                                      },
                                                      child: PageInkLayer(
                                                        listenerKey:
                                                            const ValueKey(
                                                          'drawing-input',
                                                        ),
                                                        controller: _controller,
                                                        mode: CanvasEditorMode
                                                            .draw,
                                                        pageWidth:
                                                            inkPage.width,
                                                        pageHeight:
                                                            inkPage.height,
                                                        isDarkBackground:
                                                            isDarkBg,
                                                        preserveRulerTool: true,
                                                        onQuickShapeMessage:
                                                            (msg) {
                                                          if (!mounted) return;
                                                          ScaffoldMessenger.of(
                                                            context,
                                                          )
                                                            ..hideCurrentSnackBar()
                                                            ..showSnackBar(
                                                              SnackBar(
                                                                duration:
                                                                    const Duration(
                                                                  milliseconds:
                                                                      1100,
                                                                ),
                                                                content:
                                                                    Text(msg),
                                                              ),
                                                            );
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                                  DrawingTextBoxLayer(
                                                    boxes: _textBoxes,
                                                    selectedId:
                                                        _selectedTextBoxId,
                                                    editingId:
                                                        _editingTextBoxId,
                                                    isDarkCanvas: isDarkBg,
                                                    onSelect: (id) {
                                                      if (_editingTextBoxId !=
                                                              null &&
                                                          _editingTextBoxId !=
                                                              id) {
                                                        _finishEditingTextBox();
                                                      }
                                                      setState(
                                                        () =>
                                                            _selectedTextBoxId =
                                                                id,
                                                      );
                                                    },
                                                    onStartEdit:
                                                        _startEditingTextBox,
                                                    onFinishEdit: () =>
                                                        _finishEditingTextBox(),
                                                    onChanged: _commitTextBoxes,
                                                    onDuplicate:
                                                        _duplicateTextBox,
                                                    onDelete: _deleteTextBox,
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
                              ),
                            ),
                            Positioned(
                              right: 12,
                              bottom: 12,
                              child: Material(
                                elevation: 3,
                                borderRadius: BorderRadius.circular(20),
                                color: theme.colorScheme.surface
                                    .withValues(alpha: 0.94),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Diminuir zoom',
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon:
                                          const Icon(Icons.zoom_out, size: 17),
                                      onPressed: _zoomScale <=
                                              _minPadZoom + 0.005
                                          ? null
                                          : () => _setPadZoom(
                                                _zoomScale / 1.25,
                                                viewport,
                                              ),
                                    ),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        minimumSize: const Size(42, 32),
                                      ),
                                      onPressed: _resetPadZoom,
                                      child: Text(
                                        '${(_zoomScale * 100).round()}%',
                                        key: const ValueKey('pad-zoom-label'),
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Aumentar zoom',
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(Icons.zoom_in, size: 17),
                                      onPressed: _zoomScale >=
                                              _maxPadZoom - 0.005
                                          ? null
                                          : () => _setPadZoom(
                                                _zoomScale * 1.25,
                                                viewport,
                                              ),
                                    ),
                                    IconButton(
                                      tooltip: 'Ajustar zoom',
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(
                                        Icons.fit_screen_outlined,
                                        size: 16,
                                      ),
                                      onPressed: _resetPadZoom,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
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

/// Renderiza o papel (em branco, pautado, quadriculado ou pontilhado), a cor de
/// fundo personalizável e todos os traços vetoriais finalizados na página
/// lógica `1000 × 700`.
class InkPagePainter extends CustomPainter {
  const InkPagePainter(
    this.strokes, {
    this.paper = DrawingPaperStyle.blank,
    this.backgroundColorArgb = 0xFFFFFFFF,
    this.fallbackIsDark = false,
    this.textBoxes = const [],
  });

  final List<InkStroke> strokes;
  final DrawingPaperStyle paper;
  final int backgroundColorArgb;
  final bool fallbackIsDark;
  final List<DrawingTextBox> textBoxes;

  static void paintStroke(
    Canvas canvas,
    InkStroke s, {
    bool isDarkBackground = false,
  }) {
    UnifiedInkStrokesPainter.paintStroke(
      canvas,
      s,
      isDarkBackground: isDarkBackground,
    );
  }

  static void paintTextBox(Canvas canvas, DrawingTextBox box) {
    final hasBg = box.backgroundArgb != null;
    final padX = hasBg ? 10.0 : 0.0;
    final padY = hasBg ? 6.0 : 0.0;
    final tp = TextPainter(
      text: TextSpan(
        text: box.text,
        style: TextStyle(
          fontSize: box.fontSize,
          color: Color(box.colorArgb),
          fontWeight: box.bold ? FontWeight.w700 : FontWeight.w400,
          fontStyle: box.italic ? FontStyle.italic : FontStyle.normal,
          height: 1.25,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(20.0, box.width - padX * 2));

    if (hasBg) {
      final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(box.x, box.y, box.width, tp.height + padY * 2),
        const Radius.circular(8),
      );
      canvas.drawRRect(rrect, Paint()..color = Color(box.backgroundArgb!));
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = const Color(0x24000000)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }
    tp.paint(canvas, Offset(box.x + padX, box.y + padY));
  }

  void _paintPaper(Canvas canvas, {required bool isDark}) {
    if (paper == DrawingPaperStyle.blank) return;
    final guide = Paint()
      ..color = isDark ? const Color(0x33CBD5E1) : const Color(0xFFD6DEE8)
      ..strokeWidth = 1.0;

    switch (paper) {
      case DrawingPaperStyle.lined:
        const step = 36.0;
        for (var y = step * 2; y < inkPage.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(inkPage.width, y), guide);
        }
        final margin = Paint()
          ..color = isDark ? const Color(0x66F87171) : const Color(0xFFFCA5A5)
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
        final dot = Paint()
          ..color = isDark ? const Color(0x44CBD5E1) : const Color(0xFFBCC7D6);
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
    final bg = Color(backgroundColorArgb);
    final isDark = DrawingPad.isEffectivelyDark(
      backgroundColorArgb,
      fallbackIsDark: fallbackIsDark,
    );
    final alpha = (backgroundColorArgb >>> 24) & 0xFF;
    if (alpha > 0) {
      canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    }
    canvas.scale(size.width / inkPage.width, size.height / inkPage.height);
    _paintPaper(canvas, isDark: isDark);
    for (final s in strokes) {
      paintStroke(canvas, s, isDarkBackground: isDark);
    }
    for (final box in textBoxes) {
      paintTextBox(canvas, box);
    }
  }

  @override
  bool shouldRepaint(InkPagePainter old) =>
      old.strokes != strokes ||
      old.paper != paper ||
      old.backgroundColorArgb != backgroundColorArgb ||
      old.fallbackIsDark != fallbackIsDark ||
      old.textBoxes != textBoxes;
}
