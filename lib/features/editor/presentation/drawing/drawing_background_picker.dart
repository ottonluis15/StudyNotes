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

/// Abre o seletor de estilo de papel e cor de fundo (presets + HSV/HEX livre)
/// para o `DrawingPad`, como BottomSheet no mobile e Dialog no desktop.
Future<void> showDrawingBackgroundSheet(
  BuildContext context, {
  required DrawingPaperStyle currentPaper,
  required int currentColorArgb,
  required ValueChanged<DrawingPaperStyle> onPaperChanged,
  required ValueChanged<int> onColorChanged,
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
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.88,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: _DrawingBackgroundPickerBody(
                initialPaper: currentPaper,
                initialColorArgb: currentColorArgb,
                onPaperChanged: onPaperChanged,
                onColorChanged: onColorChanged,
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
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 680),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: _DrawingBackgroundPickerBody(
              initialPaper: currentPaper,
              initialColorArgb: currentColorArgb,
              onPaperChanged: onPaperChanged,
              onColorChanged: onColorChanged,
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
    required this.onPaperChanged,
    required this.onColorChanged,
    required this.onClose,
  });

  final DrawingPaperStyle initialPaper;
  final int initialColorArgb;
  final ValueChanged<DrawingPaperStyle> onPaperChanged;
  final ValueChanged<int> onColorChanged;
  final VoidCallback onClose;

  @override
  State<_DrawingBackgroundPickerBody> createState() =>
      _DrawingBackgroundPickerBodyState();
}

class _DrawingBackgroundPickerBodyState
    extends State<_DrawingBackgroundPickerBody> {
  late DrawingPaperStyle _paper = widget.initialPaper;
  late HSVColor _hsv = HSVColor.fromColor(
    Color(widget.initialColorArgb | 0xFF000000),
  );
  late final TextEditingController _hexController = TextEditingController(
    text: _formatHex(widget.initialColorArgb),
  );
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
    return 0xFF000000 | parsed;
  }

  int get _currentArgb => _hsv.toColor().toARGB32() | 0xFF000000;

  void _applyPaper(DrawingPaperStyle next) {
    setState(() => _paper = next);
    widget.onPaperChanged(next);
  }

  void _applyHsv(HSVColor next, {bool syncHex = true}) {
    final argb = next.toColor().toARGB32() | 0xFF000000;
    setState(() {
      _hsv = next;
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
    _applyHsv(HSVColor.fromColor(Color(opaque)));
  }

  void _onHexChanged(String raw) {
    final parsed = _parseHex(raw);
    if (parsed == null) {
      setState(() {
        _hexError = raw.trim().isEmpty ? null : 'Use #RRGGBB (6 dígitos)';
      });
      return;
    }
    _applyHsv(HSVColor.fromColor(Color(parsed)), syncHex: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final currentColor = Color(_currentArgb);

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
        Text('Cores pré-programadas', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in kDrawingBackgroundPresets)
              Tooltip(
                message: preset.label,
                child: InkWell(
                  key: ValueKey('drawing-bg-preset-${preset.argb.toRadixString(16)}'),
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => _applyPreset(preset.argb),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Color(preset.argb),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _currentArgb == preset.argb
                            ? scheme.primary
                            : scheme.outlineVariant,
                        width: _currentArgb == preset.argb ? 3.0 : 1.2,
                      ),
                    ),
                    child: _currentArgb == preset.argb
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
        const SizedBox(height: 16),
        Text('Cor personalizada', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        _SaturationValueBox(
          hsv: _hsv,
          onChanged: (sv) => _applyHsv(
            _hsv.withSaturation(sv.$1).withValue(sv.$2),
          ),
        ),
        const SizedBox(height: 10),
        _HueSlider(
          hue: _hsv.hue,
          onChanged: (h) => _applyHsv(_hsv.withHue(h)),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: currentColor,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: scheme.outlineVariant),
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
