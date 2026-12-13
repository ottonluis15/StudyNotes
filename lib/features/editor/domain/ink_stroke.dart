import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:uuid/uuid.dart';

const inkPage = Size(1000, 720);
const drawingNodeType = 'study_drawing';

/// Padrões de folha disponíveis para o canvas de escrita à mão.
enum DrawingPaperStyle {
  blank('blank', 'Em branco'),
  lined('lined', 'Pautado'),
  grid('grid', 'Quadriculado'),
  dotted('dotted', 'Pontilhado');

  const DrawingPaperStyle(this.key, this.label);

  final String key;
  final String label;

  static DrawingPaperStyle fromKey(Object? raw) {
    for (final style in values) {
      if (style.key == raw) return style;
    }
    return DrawingPaperStyle.blank;
  }
}

class InkPoint {
  const InkPoint(this.position, this.pressure, this.tilt, this.orientation);

  final Offset position;
  final double pressure;
  final double tilt;
  final double orientation;

  InkPoint shifted(Offset delta) =>
      InkPoint(position + delta, pressure, tilt, orientation);
}

/// Traço vetorial imutável. Cada amostra ocupa exatamente 20 bytes little-endian
/// (5 × Float32): X, Y, pressão normalizada [0..1], inclinação e orientação (rad).
class InkStroke {
  InkStroke(this.id, this.tool, this.argb, this.width, List<InkPoint> samples)
      : points = List.unmodifiable(samples);

  final String id;
  final String tool;
  final int argb;
  final double width;
  final List<InkPoint> points;

  static const uuid = Uuid();

  bool get marker => tool == 'marker';
  double get opacity => marker ? 0.34 : 1.0;

  late final Rect bounds = geometry.getBounds();

  late final Path geometry = () {
    final path = Path();
    for (var i = 0; i < points.length; ++i) {
      append(path, i == 0 ? null : points[i - 1], points[i], width, marker);
    }
    return path;
  }();

  /// Une os segmentos em uma única silhueta para opacidade uniforme no marca-texto
  /// e variação orgânica por pressão, inclinação (`tilt`) e direção (`orientation`).
  static void append(
    Path path,
    InkPoint? previous,
    InkPoint point,
    double width,
    bool marker,
  ) {
    double radius(InkPoint p, {double? strokeAngle}) {
      final base = width * (marker ? 1.45 : 0.5) * (0.35 + 1.1 * p.pressure);
      final tiltSin = math.sin(p.tilt.abs().clamp(0.0, math.pi / 2));
      // Quando a caneta está inclinada, modula a espessura conforme o ângulo da ponta.
      final directional = strokeAngle == null || tiltSin < 0.05
          ? 1.0
          : 0.78 + 0.22 * math.sin(strokeAngle - p.orientation).abs();
      return base * (1.0 + 0.65 * tiltSin * directional);
    }

    if (previous == null) {
      final r = radius(point);
      path.addOval(Rect.fromCircle(center: point.position, radius: r));
      return;
    }

    final diff = point.position - previous.position;
    if (diff.distance < 0.001) return;
    final strokeAngle = math.atan2(diff.dy, diff.dx);
    final r = radius(point, strokeAngle: strokeAngle);
    final oldRadius = radius(previous, strokeAngle: strokeAngle);
    path.addOval(Rect.fromCircle(center: point.position, radius: r));
    final normal = Offset(-diff.dy, diff.dx) / diff.distance;
    path.addPolygon([
      previous.position - normal * oldRadius,
      point.position - normal * r,
      point.position + normal * r,
      previous.position + normal * oldRadius,
    ], true);
  }

  /// Ajusta o ponto final da régua para múltiplos de 45° quando solicitado
  /// (tecla Shift ou proximidade angular inferior a 3,5°).
  static Offset snapRulerEnd(
    Offset origin,
    Offset target, {
    bool forceSnap = false,
  }) {
    final diff = target - origin;
    final length = diff.distance;
    if (length < 1.0) return target;
    final angle = math.atan2(diff.dy, diff.dx);
    const step = math.pi / 4; // 45 graus
    final nearest = (angle / step).round() * step;
    final deltaAngle = (angle - nearest).abs();
    const threshold = 3.5 * math.pi / 180;
    if (!forceSnap && deltaAngle > threshold) return target;

    final snapped = origin + Offset(math.cos(nearest), math.sin(nearest)) * length;
    return Offset(
      snapped.dx.clamp(0.0, inkPage.width),
      snapped.dy.clamp(0.0, inkPage.height),
    );
  }

  /// Codifica os pontos no formato binário little-endian (20 bytes/ponto).
  late final Uint8List bytes = () {
    final out = ByteData(points.length * 20);
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final values = [
        p.position.dx,
        p.position.dy,
        p.pressure,
        p.tilt,
        p.orientation,
      ];
      for (var j = 0; j < 5; j++) {
        out.setFloat32(i * 20 + j * 4, values[j], Endian.little);
      }
    }
    return out.buffer.asUint8List();
  }();

  late final Map<String, dynamic> attributes = {
    'id': id,
    'tool': tool,
    'color': argb,
    'width': width,
    'points': base64Encode(bytes),
  };

  static InkStroke read(Map value) {
    final decoded = base64Decode(value['points'] as String);
    if (decoded.isEmpty || decoded.length % 20 != 0) {
      throw const FormatException('Traço inválido');
    }
    final data = ByteData.sublistView(decoded);
    double at(int i) => data.getFloat32(i, Endian.little);
    return InkStroke(
      value['id'] as String,
      value['tool'] as String,
      value['color'] as int,
      (value['width'] as num).toDouble(),
      [
        for (var i = 0; i < decoded.length; i += 20)
          InkPoint(
            Offset(at(i), at(i + 4)),
            at(i + 8),
            at(i + 12),
            at(i + 16),
          ),
      ],
    );
  }

  /// Toda transformação gera um novo ID, preservando imutabilidade por ID no SQLite.
  InkStroke moved(Offset delta) => InkStroke(
        uuid.v4(),
        tool,
        argb,
        width,
        points.map((p) => p.shifted(delta)).toList(),
      );

  InkStroke recolored(int nextArgb) =>
      InkStroke(uuid.v4(), tool, nextArgb, width, points);

  InkStroke resized(double nextWidth) =>
      InkStroke(uuid.v4(), tool, argb, nextWidth, points);

  InkStroke duplicated({Offset offset = const Offset(20, 20)}) {
    final safeDx = offset.dx.clamp(-bounds.left, inkPage.width - bounds.right);
    final safeDy = offset.dy.clamp(-bounds.top, inkPage.height - bounds.bottom);
    return moved(Offset(safeDx.toDouble(), safeDy.toDouble()));
  }

  bool intersects(Rect box) {
    if (!bounds.overlaps(box)) return false;
    return box.contains(points.first.position) ||
        touches(box.topLeft, box.topRight, 0.5) ||
        touches(box.topRight, box.bottomRight, 0.5) ||
        touches(box.bottomRight, box.bottomLeft, 0.5) ||
        touches(box.bottomLeft, box.topLeft, 0.5);
  }

  bool touches(Offset a, Offset b, double tolerance) {
    final area = Rect.fromPoints(a, b).inflate(tolerance);
    if (!area.overlaps(bounds)) return false;
    final reach = tolerance + width * (marker ? 2.6 : 1.0);
    var prev = points.first.position;
    for (final p in points) {
      final next = p.position;
      if (_distance(a, prev, next) <= reach ||
          _distance(b, prev, next) <= reach ||
          _distance(prev, a, b) <= reach ||
          _distance(next, a, b) <= reach ||
          _crosses(a, b, prev, next)) {
        return true;
      }
      prev = next;
    }
    return false;
  }

  static double _distance(Offset p, Offset a, Offset b) {
    final d = b - a;
    if (d.distanceSquared == 0) return (p - a).distance;
    final t =
        (((p.dx - a.dx) * d.dx + (p.dy - a.dy) * d.dy) / d.distanceSquared)
            .clamp(0.0, 1.0);
    return (p - (a + d * t)).distance;
  }

  static bool _crosses(Offset a, Offset b, Offset c, Offset d) {
    double side(Offset p1, Offset p2, Offset p3) =>
        (p2.dx - p1.dx) * (p3.dy - p1.dy) - (p2.dy - p1.dy) * (p3.dx - p1.dx);
    return side(a, b, c) * side(a, b, d) < 0 &&
        side(c, d, a) * side(c, d, b) < 0;
  }
}
