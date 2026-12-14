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
/// automaticamente linha reta, triângulo, retângulo ou elipse/círculo.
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

    // 2. Formas fechadas (triângulo, elipse/círculo ou retângulo)
    final closureDist = (end - start).distance;
    if (diag >= 36 && closureDist <= math.max(38.0, diag * 0.28)) {
      final center = box.center;
      final rx = box.width / 2;
      final ry = box.height / 2;
      if (rx >= 12 && ry >= 12) {
        // Verifica proximidade à borda do retângulo, elipse e triângulo inscrito.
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

        final triFit = _fitTriangle(raw, box, diag);
        if (triFit != null &&
            triFit.avgError <= tolerance &&
            triFit.avgError < avgRectErr * 0.85 &&
            triFit.avgError < avgEllipseErr * 0.85) {
          final v = _snapTriangleEdges(triFit.vertices);
          return _samplePolyline([v[0], v[1], v[2], v[0]], mk);
        }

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

  /// Ajusta o triângulo de maior área inscrito nos pontos do traço (2 passagens)
  /// e calcula o erro médio de distância às 3 arestas com validação de cobertura.
  static ({List<Offset> vertices, double avgError})? _fitTriangle(
    List<InkPoint> raw,
    Rect box,
    double diag,
  ) {
    final pts = [for (final p in raw) p.position];
    if (pts.length < 6) return null;

    var cx = 0.0;
    var cy = 0.0;
    for (final p in pts) {
      cx += p.dx;
      cy += p.dy;
    }
    final centroid = Offset(cx / pts.length, cy / pts.length);

    // 1º vértice: ponto mais distante do centroide.
    var a = pts.first;
    var bestD = -1.0;
    for (final p in pts) {
      final d = (p - centroid).distanceSquared;
      if (d > bestD) {
        bestD = d;
        a = p;
      }
    }

    // 2º vértice: ponto mais distante de A.
    var b = a;
    bestD = -1.0;
    for (final p in pts) {
      final d = (p - a).distanceSquared;
      if (d > bestD) {
        bestD = d;
        b = p;
      }
    }

    Offset farthestFromEdge(Offset p1, Offset p2) {
      var best = p1;
      var bestArea = -1.0;
      for (final p in pts) {
        final area = _twiceTriangleArea(p1, p2, p);
        if (area > bestArea) {
          bestArea = area;
          best = p;
        }
      }
      return best;
    }

    // 3º vértice e refinamento em 2 passagens para convergir ao triângulo ótimo.
    var c = farthestFromEdge(a, b);
    for (var pass = 0; pass < 2; pass++) {
      a = farthestFromEdge(b, c);
      b = farthestFromEdge(a, c);
      c = farthestFromEdge(a, b);
    }

    final e1 = (b - a).distance;
    final e2 = (c - b).distance;
    final e3 = (a - c).distance;
    final minEdge = math.max(20.0, diag * 0.24);
    if (e1 < minEdge || e2 < minEdge || e3 < minEdge) return null;

    final area = _twiceTriangleArea(a, b, c) / 2.0;
    final boxArea = box.width * box.height;
    if (boxArea <= 0 || area < boxArea * 0.22) return null;

    // Mede distância média e verifica se os 3 lados possuem pontos próximos.
    var errSum = 0.0;
    final edgeHits = [0, 0, 0];
    final hitThreshold = math.max(14.0, diag * 0.12);
    for (final p in pts) {
      final d0 = _distToSegment(p, a, b);
      final d1 = _distToSegment(p, b, c);
      final d2 = _distToSegment(p, c, a);
      if (d0 <= d1 && d0 <= d2) {
        errSum += d0;
        if (d0 <= hitThreshold) edgeHits[0]++;
      } else if (d1 <= d2) {
        errSum += d1;
        if (d1 <= hitThreshold) edgeHits[1]++;
      } else {
        errSum += d2;
        if (d2 <= hitThreshold) edgeHits[2]++;
      }
    }
    if (edgeHits.any((h) => h < 2)) return null;

    // Ordena os vértices em sentido horário para traço limpo.
    final verts = [a, b, c];
    final triCenter = Offset((a.dx + b.dx + c.dx) / 3, (a.dy + b.dy + c.dy) / 3);
    verts.sort((p1, p2) {
      final a1 = math.atan2(p1.dy - triCenter.dy, p1.dx - triCenter.dx);
      final a2 = math.atan2(p2.dy - triCenter.dy, p2.dx - triCenter.dx);
      return a1.compareTo(a2);
    });

    return (vertices: verts, avgError: errSum / pts.length);
  }

  /// Alinha suavemente lados quase horizontais ou verticais (dentro de 5°).
  static List<Offset> _snapTriangleEdges(List<Offset> verts) {
    final out = List<Offset>.of(verts);
    const snapRad = 5.0 * math.pi / 180.0;
    for (var i = 0; i < 3; i++) {
      final j = (i + 1) % 3;
      final a = out[i];
      final b = out[j];
      final dx = (b.dx - a.dx).abs();
      final dy = (b.dy - a.dy).abs();
      if (dx > 16 && math.atan2(dy, dx) < snapRad) {
        final avgY = (a.dy + b.dy) / 2.0;
        out[i] = Offset(a.dx, avgY);
        out[j] = Offset(b.dx, avgY);
      } else if (dy > 16 && math.atan2(dx, dy) < snapRad) {
        final avgX = (a.dx + b.dx) / 2.0;
        out[i] = Offset(avgX, a.dy);
        out[j] = Offset(avgX, b.dy);
      }
    }
    return out;
  }

  static double _twiceTriangleArea(Offset a, Offset b, Offset c) =>
      ((b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx)).abs();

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
