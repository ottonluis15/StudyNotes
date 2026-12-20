import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../domain/ink_stroke.dart';

/// Paleta de cores pré-programadas para o fundo do painel de desenho.
const List<({String label, int argb})> kDrawingBackgroundPresets = [
  (label: 'Branco papel', argb: 0xFFFFFFFF),
  (label: 'Creme caderno', argb: 0xFFFDFBF2),
  (label: 'Cinza suave', argb: 0xFFF3F4F6),
  (label: 'Azul suave', argb: 0xFFEFF6FF),
  (label: 'Verde suave', argb: 0xFFF0FDF4),
  (label: 'Amarelo suave', argb: 0xFFFEF9C3),
  (label: 'Rosa suave', argb: 0xFFFDF2F8),
  (label: 'Quadro escuro', argb: 0xFF181C24),
  (label: 'Quadro-negro', argb: 0xFF14332A),
  (label: 'Preto', argb: 0xFF0B0F17),
];

/// Paleta rápida para a cor do contorno (borda) da caixa de desenho.
const List<({String label, int argb})> kDrawingBorderPresets = [
  (label: 'Cinza claro', argb: 0xFFCBD5E1),
  (label: 'Grafite', argb: 0xFF475569),
  (label: 'Preto', argb: 0xFF0F172A),
  (label: 'Azul', argb: 0xFF2563EB),
  (label: 'Verde', argb: 0xFF16A34A),
  (label: 'Vermelho', argb: 0xFFDC2626),
  (label: 'Âmbar', argb: 0xFFD97706),
  (label: 'Roxo', argb: 0xFF7C3AED),
  (label: 'Branco', argb: 0xFFFFFFFF),
];

/// Pinta um padrão quadriculado sutil para visualizar transparência.
class CheckerboardPainter extends CustomPainter {
  const CheckerboardPainter({
    this.cellSize = 10.0,
    this.lightColor = const Color(0xFFFFFFFF),
    this.darkColor = const Color(0xFFE2E8F0),
  });

  final double cellSize;
  final Color lightColor;
  final Color darkColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = lightColor);
    final paint = Paint()..color = darkColor;
    final cols = (size.width / cellSize).ceil();
    final rows = (size.height / cellSize).ceil();
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        if ((r + c).isOdd) {
          canvas.drawRect(
            Rect.fromLTWH(c * cellSize, r * cellSize, cellSize, cellSize),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(CheckerboardPainter old) =>
      old.cellSize != cellSize ||
      old.lightColor != lightColor ||
      old.darkColor != darkColor;
}

/// Abre o seletor de estilo de papel, cor/opacidade de fundo, contorno e
/// sombra para o `DrawingPad`, como BottomSheet no mobile e Dialog no desktop.
Future<void> showDrawingBackgroundSheet(
  BuildContext context, {
  required DrawingPaperStyle currentPaper,
  required int currentColorArgb,
  required ValueChanged<DrawingPaperStyle> onPaperChanged,
  required ValueChanged<int> onColorChanged,
  bool currentHasShadow = false,
  ValueChanged<bool>? onHasShadowChanged,
  bool currentHasBorder = true,
  ValueChanged<bool>? onHasBorderChanged,
  int currentBorderColorArgb = 0xFFCBD5E1,
  ValueChanged<int>? onBorderColorChanged,
  double currentBorderWidth = 1.5,
  ValueChanged<double>? onBorderWidthChanged,
}) async {
  final isCompact = Breakpoints.isCompact(context);

  if (isCompact) {
    await showModalBottomSheet<void>(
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
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.9,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: _DrawingBackgroundPickerBody(
                initialPaper: currentPaper,
                initialColorArgb: currentColorArgb,
                initialHasShadow: currentHasShadow,
                initialHasBorder: currentHasBorder,
                initialBorderColorArgb: currentBorderColorArgb,
                initialBorderWidth: currentBorderWidth,
                onPaperChanged: onPaperChanged,
                onColorChanged: onColorChanged,
                onHasShadowChanged: onHasShadowChanged,
                onHasBorderChanged: onHasBorderChanged,
                onBorderColorChanged: onBorderColorChanged,
                onBorderWidthChanged: onBorderWidthChanged,
                onClose: () => Navigator.of(ctx).pop(),
              ),
            ),
          ),
        ),
      ),
    );
  } else {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 720),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: _DrawingBackgroundPickerBody(
              initialPaper: currentPaper,
              initialColorArgb: currentColorArgb,
              initialHasShadow: currentHasShadow,
              initialHasBorder: currentHasBorder,
              initialBorderColorArgb: currentBorderColorArgb,
              initialBorderWidth: currentBorderWidth,
              onPaperChanged: onPaperChanged,
              onColorChanged: onColorChanged,
              onHasShadowChanged: onHasShadowChanged,
              onHasBorderChanged: onHasBorderChanged,
              onBorderColorChanged: onBorderColorChanged,
              onBorderWidthChanged: onBorderWidthChanged,
              onClose: () => Navigator.of(ctx).pop(),
            ),
          ),
        ),
      ),
    );
  }
}

class _DrawingBackgroundPickerBody extends StatefulWidget {
  const _DrawingBackgroundPickerBody({
    required this.initialPaper,
    required this.initialColorArgb,
    required this.initialHasShadow,
    required this.initialHasBorder,
    required this.initialBorderColorArgb,
    required this.initialBorderWidth,
    required this.onPaperChanged,
    required this.onColorChanged,
    this.onHasShadowChanged,
    this.onHasBorderChanged,
    this.onBorderColorChanged,
    this.onBorderWidthChanged,
    required this.onClose,
  });

  final DrawingPaperStyle initialPaper;
  final int initialColorArgb;
  final bool initialHasShadow;
  final bool initialHasBorder;
  final int initialBorderColorArgb;
  final double initialBorderWidth;
  final ValueChanged<DrawingPaperStyle> onPaperChanged;
  final ValueChanged<int> onColorChanged;
  final ValueChanged<bool>? onHasShadowChanged;
  final ValueChanged<bool>? onHasBorderChanged;
  final ValueChanged<int>? onBorderColorChanged;
  final ValueChanged<double>? onBorderWidthChanged;
  final VoidCallback onClose;

  @override
  State<_DrawingBackgroundPickerBody> createState() =>
      _DrawingBackgroundPickerBodyState();
}

class _DrawingBackgroundPickerBodyState
    extends State<_DrawingBackgroundPickerBody> {
  late DrawingPaperStyle _paper = widget.initialPaper;
  late double _alpha = ((widget.initialColorArgb >>> 24) & 0xFF) / 255.0;
  late HSVColor _hsv = HSVColor.fromColor(
    Color(widget.initialColorArgb | 0xFF000000),
  );
  late final TextEditingController _hexController = TextEditingController(
    text: _formatHex(widget.initialColorArgb),
  );
  late bool _hasShadow = widget.initialHasShadow;
  late bool _hasBorder = widget.initialHasBorder;
  late int _borderColorArgb = widget.initialBorderColorArgb;
  late double _borderWidth = widget.initialBorderWidth.clamp(1.0, 6.0);
  String? _hexError;

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  static String _formatHex(int argb) {
    final rgb = argb & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  static int? _parseHex(String raw) {
    var cleaned = raw.trim().toUpperCase();
    if (cleaned.startsWith('#')) cleaned = cleaned.substring(1);
    if (cleaned.length != 6) return null;
    final parsed = int.tryParse(cleaned, radix: 16);
    if (parsed == null) return null;
    return parsed & 0x00FFFFFF;
  }

  int _composeArgb(HSVColor hsv, double alpha) {
    final rgb = hsv.toColor().toARGB32() & 0x00FFFFFF;
    final a = (alpha.clamp(0.0, 1.0) * 255.0).round() & 0xFF;
    return (a << 24) | rgb;
  }

  int get _currentArgb => _composeArgb(_hsv, _alpha);
  int get _currentRgbOpaque => _hsv.toColor().toARGB32() | 0xFF000000;

  void _applyPaper(DrawingPaperStyle next) {
    setState(() => _paper = next);
    widget.onPaperChanged(next);
  }

  void _applyHsv(
    HSVColor next, {
    double? nextAlpha,
    bool syncHex = true,
  }) {
    final resolvedAlpha = (nextAlpha ?? _alpha).clamp(0.0, 1.0).toDouble();
    final argb = _composeArgb(next, resolvedAlpha);
    setState(() {
      _hsv = next;
      _alpha = resolvedAlpha;
      _hexError = null;
      if (syncHex) {
        final hex = _formatHex(argb);
        _hexController.value = TextEditingValue(
          text: hex,
          selection: TextSelection.collapsed(offset: hex.length),
        );
      }
    });
    widget.onColorChanged(argb);
  }

  void _applyPreset(int argb) {
    final opaque = argb | 0xFF000000;
    final nextAlpha = _alpha <= 0.01 ? 1.0 : _alpha;
    _applyHsv(HSVColor.fromColor(Color(opaque)), nextAlpha: nextAlpha);
  }

  void _onHexChanged(String raw) {
    final rgb = _parseHex(raw);
    if (rgb == null) {
      setState(() {
        _hexError = raw.trim().isEmpty ? null : 'Use #RRGGBB (6 dígitos)';
      });
      return;
    }
    _applyHsv(
      HSVColor.fromColor(Color(0xFF000000 | rgb)),
      nextAlpha: _alpha <= 0.01 ? 1.0 : _alpha,
      syncHex: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final currentColor = Color(_currentArgb);
    final hasStyleCallbacks = widget.onHasShadowChanged != null ||
        widget.onHasBorderChanged != null ||
        widget.onBorderColorChanged != null ||
        widget.onBorderWidthChanged != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(LucideIcons.palette, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Papel e cor de fundo',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton(
              onPressed: widget.onClose,
              child: const Text('Fechar'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Estilo do papel', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final style in DrawingPaperStyle.values)
              ChoiceChip(
                label: Text(style.label),
                selected: _paper == style,
                onSelected: (_) => _applyPaper(style),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                'Cores pré-programadas',
                style: theme.textTheme.labelLarge,
              ),
            ),
            TextButton.icon(
              key: const ValueKey('drawing-bg-transparent-btn'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(LucideIcons.ban, size: 14),
              label: const Text('Transparente'),
              onPressed: () => _applyHsv(_hsv, nextAlpha: 0.0),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in kDrawingBackgroundPresets)
              Tooltip(
                message: preset.label,
                child: InkWell(
                  key: ValueKey(
                    'drawing-bg-preset-${preset.argb.toRadixString(16)}',
                  ),
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => _applyPreset(preset.argb),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Color(preset.argb),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _currentRgbOpaque == preset.argb && _alpha > 0.01
                            ? scheme.primary
                            : scheme.outlineVariant,
                        width: _currentRgbOpaque == preset.argb && _alpha > 0.01
                            ? 3.0
                            : 1.2,
                      ),
                    ),
                    child: _currentRgbOpaque == preset.argb && _alpha > 0.01
                        ? Icon(
                            Icons.check,
                            size: 16,
                            color: Color(preset.argb).computeLuminance() < 0.42
                                ? Colors.white
                                : Colors.black87,
                          )
                        : null,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        // Slider de transparência/opacidade do fundo
        Row(
          children: [
            Expanded(
              child: Text(
                'Opacidade do fundo',
                style: theme.textTheme.labelLarge,
              ),
            ),
            Text(
              '${(_alpha * 100).round()}%',
              key: const ValueKey('drawing-bg-opacity-label'),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        Slider(
          key: const ValueKey('drawing-bg-opacity-slider'),
          value: _alpha,
          min: 0.0,
          max: 1.0,
          divisions: 20,
          label: '${(_alpha * 100).round()}%',
          onChanged: (v) => _applyHsv(_hsv, nextAlpha: v),
        ),
        const SizedBox(height: 8),
        Text('Cor personalizada', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        _SaturationValueBox(
          hsv: _hsv,
          onChanged: (sv) => _applyHsv(
            _hsv.withSaturation(sv.$1).withValue(sv.$2),
            nextAlpha: _alpha <= 0.01 ? 1.0 : _alpha,
          ),
        ),
        const SizedBox(height: 10),
        _HueSlider(
          hue: _hsv.hue,
          onChanged: (h) => _applyHsv(
            _hsv.withHue(h),
            nextAlpha: _alpha <= 0.01 ? 1.0 : _alpha,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 42,
                height: 42,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const CustomPaint(
                      painter: CheckerboardPainter(cellSize: 7),
                    ),
                    Container(
                      decoration: BoxDecoration(
                        color: currentColor,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _hasBorder
                              ? Color(_borderColorArgb)
                              : scheme.outlineVariant,
                          width: _hasBorder ? _borderWidth.clamp(1.0, 4.0) : 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: const ValueKey('drawing-bg-hex-input'),
                controller: _hexController,
                decoration: InputDecoration(
                  labelText: 'Código HEX',
                  hintText: '#FFFFFF',
                  isDense: true,
                  errorText: _hexError,
                  border: const OutlineInputBorder(),
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
                  LengthLimitingTextInputFormatter(7),
                ],
                onChanged: _onHexChanged,
                onSubmitted: _onHexChanged,
              ),
            ),
          ],
        ),
        if (hasStyleCallbacks) ...[
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Text('Contorno e sombra', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          if (widget.onHasShadowChanged != null)
            SwitchListTile(
              key: const ValueKey('drawing-shadow-switch'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Sombra atrás do desenho'),
              value: _hasShadow,
              onChanged: (v) {
                setState(() => _hasShadow = v);
                widget.onHasShadowChanged?.call(v);
              },
            ),
          if (widget.onHasBorderChanged != null)
            SwitchListTile(
              key: const ValueKey('drawing-border-switch'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Contorno (borda)'),
              value: _hasBorder,
              onChanged: (v) {
                setState(() => _hasBorder = v);
                widget.onHasBorderChanged?.call(v);
              },
            ),
          if (_hasBorder &&
              (widget.onBorderColorChanged != null ||
                  widget.onBorderWidthChanged != null)) ...[
            if (widget.onBorderColorChanged != null) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in kDrawingBorderPresets)
                    Tooltip(
                      message: preset.label,
                      child: InkWell(
                        key: ValueKey(
                          'drawing-border-color-${preset.argb.toRadixString(16)}',
                        ),
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          setState(() => _borderColorArgb = preset.argb);
                          widget.onBorderColorChanged?.call(preset.argb);
                        },
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: Color(preset.argb),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _borderColorArgb == preset.argb
                                  ? scheme.primary
                                  : scheme.outlineVariant,
                              width: _borderColorArgb == preset.argb ? 2.8 : 1.1,
                            ),
                          ),
                          child: _borderColorArgb == preset.argb
                              ? Icon(
                                  Icons.check,
                                  size: 13,
                                  color: Color(preset.argb).computeLuminance() <
                                          0.42
                                      ? Colors.white
                                      : Colors.black87,
                                )
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (widget.onBorderWidthChanged != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Espessura do contorno',
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                  Text(
                    '${_borderWidth.toStringAsFixed(1)} px',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Slider(
                key: const ValueKey('drawing-border-width-slider'),
                value: _borderWidth,
                min: 1.0,
                max: 6.0,
                divisions: 10,
                onChanged: (v) {
                  setState(() => _borderWidth = v);
                  widget.onBorderWidthChanged?.call(v);
                },
              ),
            ],
          ],
        ],
      ],
    );
  }
}

class _SaturationValueBox extends StatelessWidget {
  const _SaturationValueBox({
    required this.hsv,
    required this.onChanged,
  });

  final HSVColor hsv;
  final ValueChanged<(double, double)> onChanged;

  void _handle(Offset local, Size size) {
    final s = (local.dx / size.width).clamp(0.0, 1.0).toDouble();
    final v = (1.0 - local.dy / size.height).clamp(0.0, 1.0).toDouble();
    onChanged((s, v));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, limits) {
        const height = 156.0;
        final size = Size(limits.maxWidth, height);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanDown: (d) => _handle(d.localPosition, size),
          onPanUpdate: (d) => _handle(d.localPosition, size),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: CustomPaint(
                painter: _SatValPainter(hsv: hsv),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SatValPainter extends CustomPainter {
  const _SatValPainter({required this.hsv});

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hueColor = HSVColor.fromAHSV(1.0, hsv.hue, 1.0, 1.0).toColor();
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.white, hueColor],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );
    final cx = hsv.saturation * size.width;
    final cy = (1.0 - hsv.value) * size.height;
    canvas.drawCircle(
      Offset(cx, cy),
      8,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      9.2,
      Paint()
        ..color = Colors.black54
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(_SatValPainter old) => old.hsv != hsv;
}

class _HueSlider extends StatelessWidget {
  const _HueSlider({
    required this.hue,
    required this.onChanged,
  });

  final double hue;
  final ValueChanged<double> onChanged;

  void _handle(Offset local, double width) {
    final next = ((local.dx / width).clamp(0.0, 1.0) * 360.0).toDouble();
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, limits) {
        const height = 22.0;
        final width = limits.maxWidth;
        final thumbX = (hue / 360.0).clamp(0.0, 1.0) * width;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanDown: (d) => _handle(d.localPosition, width),
          onPanUpdate: (d) => _handle(d.localPosition, width),
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 14,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(7),
                    gradient: const LinearGradient(
                      colors: [
                        Color(0xFFFF0000),
                        Color(0xFFFFFF00),
                        Color(0xFF00FF00),
                        Color(0xFF00FFFF),
                        Color(0xFF0000FF),
                        Color(0xFFFF00FF),
                        Color(0xFFFF0000),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: (thumbX - 8).clamp(0.0, (width - 16).clamp(0.0, width)),
                  child: Container(
                    width: 16,
                    height: 20,
                    decoration: BoxDecoration(
                      color: HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.white, width: 2.2),
                      boxShadow: const [
                        BoxShadow(color: Color(0x44000000), blurRadius: 3),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
