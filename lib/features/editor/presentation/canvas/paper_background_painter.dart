import 'package:flutter/material.dart';

import '../../domain/ink_stroke.dart';
import '../../domain/note_page_config.dart';

/// Renderiza o fundo da folha unificada com cor personalizável (padrão branco
/// papel) e padrões realistas: liso, pautado (com margem opcional), quadriculado
/// ou pontilhado, com contraste automático das guias para fundos claros/escuros.
class PaperBackgroundPainter extends CustomPainter {
  const PaperBackgroundPainter({
    required this.config,
    required this.themeSurface,
  });

  final NotePageConfig config;
  final Color themeSurface;

  /// Pinta o papel diretamente em qualquer [Canvas] (usado tanto na UI quanto na
  /// rasterização da exportação PDF/PNG).
  static void paintPaper(
    Canvas canvas,
    Size size, {
    required NotePageConfig config,
    required Color themeSurface,
  }) {
    final bg = config.resolveBackground(themeSurface);
    final isDark = config.isDarkBackground(themeSurface);

    canvas.drawRect(Offset.zero & size, Paint()..color = bg);

    if (config.paper == DrawingPaperStyle.blank) return;

    final step = config.lineSpacing.clamp(20.0, 56.0);
    final lineColor = isDark
        ? const Color(0x2E94A3B8)
        : const Color(0xFFCBD5E1).withValues(alpha: 0.72);
    final guidePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.0;

    switch (config.paper) {
      case DrawingPaperStyle.lined:
        // Cabeçalho superior livre antes da primeira pauta, como folha de caderno.
        final startY = step * 2.5;
        for (var y = startY; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), guidePaint);
        }
        if (config.showMarginLine) {
          final marginPaint = Paint()
            ..color = isDark
                ? const Color(0x4DF87171)
                : const Color(0xFFFCA5A5).withValues(alpha: 0.85)
            ..strokeWidth = 1.25;
          canvas.drawLine(
            const Offset(68, 0),
            Offset(68, size.height),
            marginPaint,
          );
        }
      case DrawingPaperStyle.grid:
        for (var x = step; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), guidePaint);
        }
        for (var y = step; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), guidePaint);
        }
      case DrawingPaperStyle.dotted:
        final dotPaint = Paint()
          ..color = isDark
              ? const Color(0x4D94A3B8)
              : const Color(0xFF94A3B8).withValues(alpha: 0.65);
        for (var y = step; y < size.height; y += step) {
          for (var x = step; x < size.width; x += step) {
            canvas.drawCircle(Offset(x, y), 1.35, dotPaint);
          }
        }
      case DrawingPaperStyle.blank:
        break;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    paintPaper(canvas, size, config: config, themeSurface: themeSurface);
  }

  @override
  bool shouldRepaint(PaperBackgroundPainter oldDelegate) =>
      oldDelegate.config != config || oldDelegate.themeSurface != themeSurface;
}
