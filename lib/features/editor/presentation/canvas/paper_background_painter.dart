import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../domain/ink_stroke.dart';
import '../../domain/note_page_config.dart';

/// Métricas tipográficas exatas para alinhar o modo Texto às guias horizontais
/// nos estilos pautado, quadriculado e pontilhado — garantindo que cada linha
/// (e cada Enter) avance exatamente para a linha seguinte da folha.
class PaperLineMetrics {
  const PaperLineMetrics({
    required this.alignToLines,
    required this.step,
    required this.fontSize,
    required this.lineHeightRatio,
    required this.editorTopPadding,
    required this.firstRuledLineY,
    required this.dividerVerticalPadding,
  });

  final bool alignToLines;
  final double step;
  final double fontSize;
  final double lineHeightRatio;
  final double editorTopPadding;
  final double? firstRuledLineY;
  final double dividerVerticalPadding;

  /// Calcula as métricas exatas a partir da configuração da folha, tamanho da
  /// fonte do usuário e altura atual do cabeçalho (título + tags).
  static PaperLineMetrics compute({
    required NotePageConfig config,
    required double requestedFontSize,
    required double headerHeight,
  }) {
    final step = config.lineSpacing.clamp(20.0, 56.0);
    if (config.paper == DrawingPaperStyle.blank) {
      return PaperLineMetrics(
        alignToLines: false,
        step: step,
        fontSize: requestedFontSize,
        lineHeightRatio: 1.55,
        editorTopPadding: 8.0,
        firstRuledLineY: null,
        dividerVerticalPadding: 8.0,
      );
    }

    // Limita a fonte a 68% do espaçamento para caber folgada dentro da pauta.
    final effectiveFont = math.min(requestedFontSize, step * 0.68);
    final lineHeightRatio = step / effectiveFont;

    // Com leadingDistribution.even e applyHeightToFirstAscent/LastDescent = true,
    // cada linha ocupa exatamente `step` px e o glifo fica centralizado no slot
    // com `(step - effectiveFont) / 2` acima e abaixo. Deslocar o topo em
    // `baselineNudge` posiciona a base das letras logo acima da linha da folha.
    final halfLeading = (step - effectiveFont) / 2.0;
    final baselineNudge = math.max(0.0, halfLeading - 2.0);

    if (config.paper == DrawingPaperStyle.lined) {
      // Primeira pauta exatamente sob a 1ª linha do editor, mantendo o
      // cabeçalho (título + tags) limpo acima das pautas como em um caderno.
      return PaperLineMetrics(
        alignToLines: true,
        step: step,
        fontSize: effectiveFont,
        lineHeightRatio: lineHeightRatio,
        editorTopPadding: baselineNudge,
        firstRuledLineY: headerHeight + step,
        dividerVerticalPadding: math.max(0.0, (step - 1.0) / 2.0),
      );
    }

    // Quadriculado e Pontilhado: guias fixas em `k * step` desde o topo.
    // Ajusta o topo do editor para que `headerHeight + snap` seja múltiplo exato
    // de `step`, alinhando todas as linhas do texto à grade/pontos.
    final remainder = headerHeight % step;
    final snapToGrid = remainder < 0.5 ? 0.0 : (step - remainder);
    return PaperLineMetrics(
      alignToLines: true,
      step: step,
      fontSize: effectiveFont,
      lineHeightRatio: lineHeightRatio,
      editorTopPadding: snapToGrid + baselineNudge,
      firstRuledLineY: null,
      dividerVerticalPadding: math.max(0.0, (step - 1.0) / 2.0),
    );
  }

  /// Estilo de título em múltiplos inteiros de [step] para nunca desalinhar os
  /// parágrafos seguintes nas folhas pautadas/quadriculadas/pontilhadas.
  TextStyle headingTextStyle(int level) {
    if (!alignToLines) {
      final sizes = [28.0, 23.0, 19.5, 17.0, 16.0, 16.0];
      final fs = sizes[(level - 1).clamp(0, sizes.length - 1)];
      return TextStyle(fontSize: fs, fontWeight: FontWeight.w700);
    }
    if (level <= 1) {
      final fs = (step * 0.90).clamp(18.0, 28.0);
      return TextStyle(
        fontSize: fs,
        height: (step * 2.0) / fs,
        fontWeight: FontWeight.w700,
      );
    }
    if (level == 2) {
      if (step >= 30.0) {
        final fs = (step * 0.72).clamp(17.0, 23.0);
        return TextStyle(
          fontSize: fs,
          height: step / fs,
          fontWeight: FontWeight.w700,
        );
      }
      const fs = 19.0;
      return TextStyle(
        fontSize: fs,
        height: (step * 2.0) / fs,
        fontWeight: FontWeight.w700,
      );
    }
    final fs = (step * 0.62).clamp(15.0, 20.0);
    return TextStyle(
      fontSize: fs,
      height: step / fs,
      fontWeight: FontWeight.w700,
    );
  }
}

/// Renderiza o fundo da folha unificada com cor personalizável (padrão branco
/// papel) e padrões realistas: liso, pautado (com margem opcional), quadriculado
/// ou pontilhado, com contraste automático das guias para fundos claros/escuros.
class PaperBackgroundPainter extends CustomPainter {
  const PaperBackgroundPainter({
    required this.config,
    required this.themeSurface,
    this.firstLineY,
  });

  final NotePageConfig config;
  final Color themeSurface;

  /// Posição Y da primeira pauta horizontal no estilo [DrawingPaperStyle.lined]
  /// (sincronizada com a primeira linha do modo Texto).
  final double? firstLineY;

  /// Pinta o papel diretamente em qualquer [Canvas] (usado tanto na UI quanto na
  /// rasterização da exportação PDF/PNG).
  static void paintPaper(
    Canvas canvas,
    Size size, {
    required NotePageConfig config,
    required Color themeSurface,
    double? firstLineY,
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
        // Cabeçalho superior livre antes da primeira pauta, alinhada ao texto.
        final startY = (firstLineY ?? (step * 2.5)).clamp(step, size.height);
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
    paintPaper(
      canvas,
      size,
      config: config,
      themeSurface: themeSurface,
      firstLineY: firstLineY,
    );
  }

  @override
  bool shouldRepaint(PaperBackgroundPainter oldDelegate) =>
      oldDelegate.config != config ||
      oldDelegate.themeSurface != themeSurface ||
      oldDelegate.firstLineY != firstLineY;
}
