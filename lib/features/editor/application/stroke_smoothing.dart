import 'dart:math' as math;
import 'dart:ui';

import '../domain/ink_stroke.dart';

/// Níveis de estabilização do traço (suavização em tempo real estilo Procreate/Krita).
enum StrokeStabilizerLevel {
  off(0.0, 'Desligado'),
  smooth(0.42, 'Suave'),
  strong(0.68, 'Forte');

  const StrokeStabilizerLevel(this.factor, this.label);

  /// Peso do ponto anterior na interpolação exponencial `[0..0.75]`.
  final double factor;
  final String label;
}

/// Aplica suavização exponencial de baixa latência a pontos de entrada.
class StrokeStabilizer {
  const StrokeStabilizer(this.level);

  final StrokeStabilizerLevel level;

  InkPoint smooth(InkPoint? previous, InkPoint incoming) {
    if (previous == null || level.factor <= 0) return incoming;
    final keep = level.factor;
    final take = 1.0 - keep;
    return InkPoint(
      Offset(
        previous.position.dx * keep + incoming.position.dx * take,
        previous.position.dy * keep + incoming.position.dy * take,
      ),
      previous.pressure * keep + incoming.pressure * take,
      previous.tilt * keep + incoming.tilt * take,
      incoming.orientation,
    );
  }
}

/// Detector de Formas Inteligentes (*QuickShape*, estilo Procreate / GoodNotes):
/// quando o usuário segura a caneta parada ao terminar um traço, reconhece
/// automaticamente linha reta, seta, retângulo ou elipse/círculo.
abstract final class QuickShapeRecognizer {
  static List<InkPoint>? recognize(List<InkPoint> raw) {
    if (raw.length < 6) return null;

    final start = raw.first.position;
    final end = raw.last.position;
    final avgPressure =
        raw.fold<double>(0, (s, p) => s + p.pressure) / raw.length;
    final avgTilt = raw.fold<double>(0, (s, p) => s + p.tilt) / raw.length;
    final avgOrient = raw.last.orientation;

    InkPoint mk(Offset pos) => InkPoint(pos, avgPressure, avgTilt, avgOrient);

    var pathLen = 0.0;
    var minX = start.dx;
    var maxX = start.dx;
    var minY = start.dy;
    var maxY = start.dy;
    for (var i = 0; i < raw.length; i++) {
      final p = raw[i].position;
      if (i > 0) pathLen += (p - raw[i - 1].position).distance;
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    if (pathLen < 24) return null;

    final box = Rect.fromLTRB(minX, minY, maxX, maxY);
    final diag = math.sqrt(box.width * box.width + box.height * box.height);
    final directDist = (end - start).distance;

    // 1. Linha reta (ou quase horizontal/vertical)
    if (directDist >= 24 && pathLen / directDist <= 1.14) {
      var maxDev = 0.0;
      for (final p in raw) {
        final dev = _distToSegment(p.position, start, end);
        if (dev > maxDev) maxDev = dev;
      }
      if (maxDev <= math.max(10.0, directDist * 0.065)) {
        final snappedEnd = InkStroke.snapRulerEnd(
          start,
          end,
          pageBounds: const Size(100000, 100000),
        );
        return _samplePolyline([start, snappedEnd], mk);
      }
    }

    // 2. Formas fechadas (elipse/círculo ou retângulo)
    final closureDist = (end - start).distance;
    if (diag >= 36 && closureDist <= math.max(38.0, diag * 0.28)) {
      final center = box.center;
      final rx = box.width / 2;
      final ry = box.height / 2;
      if (rx >= 12 && ry >= 12) {
        // Verifica proximidade à borda do retângulo vs. elipse.
        var rectErrSum = 0.0;
        var ellipseErrSum = 0.0;
        for (final p in raw) {
          final pos = p.position;
          final dRect = [
            (pos.dx - box.left).abs(),
            (pos.dx - box.right).abs(),
            (pos.dy - box.top).abs(),
            (pos.dy - box.bottom).abs(),
          ].reduce(math.min);
          rectErrSum += dRect;

          final nx = (pos.dx - center.dx) / rx;
          final ny = (pos.dy - center.dy) / ry;
          final radial = math.sqrt(nx * nx + ny * ny);
          ellipseErrSum += (radial - 1.0).abs() * ((rx + ry) / 2);
        }
        final avgRectErr = rectErrSum / raw.length;
        final avgEllipseErr = ellipseErrSum / raw.length;
        final tolerance = math.max(12.0, diag * 0.11);

        if (avgEllipseErr <= avgRectErr && avgEllipseErr <= tolerance) {
          // Se quase circular, normaliza para círculo perfeito.
          final ratio = math.min(rx, ry) / math.max(rx, ry);
          final finalRx = ratio > 0.86 ? (rx + ry) / 2 : rx;
          final finalRy = ratio > 0.86 ? (rx + ry) / 2 : ry;
          const steps = 48;
          return [
            for (var i = 0; i <= steps; i++)
              mk(
                Offset(
                  center.dx + finalRx * math.cos(2 * math.pi * i / steps),
                  center.dy + finalRy * math.sin(2 * math.pi * i / steps),
                ),
              ),
          ];
        }

        if (avgRectErr <= tolerance) {
          return _samplePolyline(
            [
              box.topLeft,
              box.topRight,
              box.bottomRight,
              box.bottomLeft,
              box.topLeft,
            ],
            mk,
          );
        }
      }
    }

    return null;
  }

  static List<InkPoint> _samplePolyline(
    List<Offset> vertices,
    InkPoint Function(Offset) mk,
  ) {
    final out = <InkPoint>[];
    for (var i = 0; i < vertices.length - 1; i++) {
      final a = vertices[i];
      final b = vertices[i + 1];
      final len = (b - a).distance;
      final steps = math.max(2, (len / 14).ceil());
      for (var s = 0; s < steps; s++) {
        final t = s / steps;
        out.add(mk(Offset.lerp(a, b, t)!));
      }
    }
    out.add(mk(vertices.last));
    return out;
  }

  static double _distToSegment(Offset p, Offset a, Offset b) {
    final d = b - a;
    if (d.distanceSquared == 0) return (p - a).distance;
    final t =
        (((p.dx - a.dx) * d.dx + (p.dy - a.dy) * d.dy) / d.distanceSquared)
            .clamp(0.0, 1.0);
    return (p - (a + d * t)).distance;
  }
}
