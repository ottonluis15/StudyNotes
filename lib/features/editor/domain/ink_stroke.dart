import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:uuid/uuid.dart';

const inkPage = Size(1000, 720);
const drawingNodeType = 'study_drawing';

/// Padrões de folha disponíveis para o canvas de escrita à mão e caderno unificado.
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

/// Modos de encaixe angular da régua.
enum RulerSnapMode {
  free('Livre'),
  step15('15°'),
  step45('45°'),
  fixed('Fixo');

  const RulerSnapMode(this.label);
  final String label;
}

/// Resultado calculado da régua com ponto final, ângulo matemático (0° para
/// direita, 90° para cima, 180° para esquerda, -90° para baixo), indicação de
/// encaixe e comprimento em pixels lógicos.
class RulerSnapResult {
  const RulerSnapResult({
    required this.end,
    required this.angleDeg,
    required this.snapped,
    required this.lengthPx,
  });

  final Offset end;
  final double angleDeg;
  final bool snapped;
  final double lengthPx;

  String get formattedAngle {
    final normalized = angleDeg.abs() < 0.05 ? 0.0 : angleDeg;
    if (snapped || (normalized - normalized.round()).abs() < 0.05) {
      return '${normalized.round()}°';
    }
    return '${normalized.toStringAsFixed(1).replaceAll('.', ',')}°';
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
  InkStroke(
    this.id,
    this.tool,
    this.argb,
    this.width,
    List<InkPoint> samples, {
    double? opacity,
  })  : points = List.unmodifiable(samples),
        opacity = (opacity ?? defaultOpacityForTool(tool)).clamp(0.05, 1.0);

  final String id;
  final String tool;
  final int argb;
  final double width;
  final double opacity;
  final List<InkPoint> points;

  static const uuid = Uuid();

  static double defaultOpacityForTool(String tool) => switch (tool) {
        'marker' => 0.34,
        'pencil' => 0.72,
        _ => 1.0,
      };

  bool get marker => tool == 'marker';
  bool get fountain => tool == 'fountain';
  bool get pencil => tool == 'pencil';
  bool get isFill => tool == 'fill';

  late final Rect bounds = geometry.getBounds();

  late final Path geometry = () {
    final path = Path();
    if (isFill) {
      if (points.length >= 3) {
        path.moveTo(points.first.position.dx, points.first.position.dy);
        for (var i = 1; i < points.length; ++i) {
          path.lineTo(points[i].position.dx, points[i].position.dy);
        }
        path.close();
      }
      return path;
    }
    for (var i = 0; i < points.length; ++i) {
      append(
        path,
        i == 0 ? null : points[i - 1],
        points[i],
        width,
        marker,
        tool: tool,
      );
    }
    return path;
  }();

  /// Verifica se este traço forma um contorno fechado (ou quase fechado / com
  /// cruzamento das pontas) e retorna os vértices do laço fechado para o balde
  /// de preenchimento vetorial, ou `null` se for um traço aberto.
  static List<InkPoint>? extractClosedLoop(InkStroke stroke) {
    if (stroke.isFill || stroke.points.length < 4) return null;
    final b = stroke.bounds;
    if (b.width < 12 || b.height < 12) return null;

    final pts = stroke.points;
    final diag = math.sqrt(b.width * b.width + b.height * b.height);
    final endGap = (pts.first.position - pts.last.position).distance;
    final closeTolerance = math.max(36.0, diag * 0.22);
    if (endGap <= closeTolerance) {
      return pts;
    }

    // Fallback para formas feitas à mão cujas pontas se cruzam antes do final.
    final n = pts.length;
    final startLimit = math.max(1, (n * 0.35).floor());
    final endStart = math.min(n - 1, (n * 0.65).ceil());
    final loopTol = math.max(24.0, diag * 0.14);
    var bestDist = double.infinity;
    var bestI = -1;
    var bestJ = -1;
    for (var i = 0; i < startLimit; i++) {
      for (var j = endStart; j < n; j++) {
        if (j - i < 5) continue;
        final d = (pts[i].position - pts[j].position).distance;
        if (d < bestDist) {
          bestDist = d;
          bestI = i;
          bestJ = j;
        }
      }
    }
    if (bestI >= 0 && bestDist <= loopTol) {
      return pts.sublist(bestI, bestJ + 1);
    }
    return null;
  }

  /// Une os segmentos em uma única silhueta para opacidade uniforme no marca-texto
  /// e variação orgânica por pincel, pressão, inclinação (`tilt`) e direção (`orientation`).
  static void append(
    Path path,
    InkPoint? previous,
    InkPoint point,
    double width,
    bool marker, {
    String? tool,
  }) {
    final effectiveTool = tool ?? (marker ? 'marker' : 'pen');

    double radius(InkPoint p, {double? strokeAngle}) {
      final tiltSin = math.sin(p.tilt.abs().clamp(0.0, math.pi / 2));
      if (effectiveTool == 'marker') {
        final base = width * 1.45 * (0.75 + 0.35 * p.pressure);
        return base * (1.0 + 0.35 * tiltSin);
      }
      if (effectiveTool == 'fountain') {
        // Ponta caligráfica: variação acentuada de pressão + ângulo da pena.
        final nibAngle = p.orientation == 0 ? math.pi / 4 : p.orientation;
        final directional = strokeAngle == null
            ? 0.85
            : 0.38 + 0.62 * math.sin(strokeAngle - nibAngle).abs();
        final pressureCurve = 0.22 + 1.35 * math.pow(p.pressure.clamp(0.0, 1.0), 1.15);
        return width * 0.58 * pressureCurve * directional * (1.0 + 0.35 * tiltSin);
      }
      if (effectiveTool == 'pencil') {
        // Lápis: largura mais suave e sensível à inclinação para sombreamento.
        final base = width * 0.44 * (0.45 + 0.8 * p.pressure);
        return base * (1.0 + 1.15 * tiltSin);
      }
      // Caneta esferográfica padrão (`pen` / `ruler`).
      final base = width * 0.5 * (0.35 + 1.1 * p.pressure);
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
  /// Calcula o ponto final da régua com encaixe magnético conforme [snapMode].
  static RulerSnapResult computeRulerEnd(
    Offset origin,
    Offset target, {
    RulerSnapMode snapMode = RulerSnapMode.step15,
    double fixedAngleDeg = 0.0,
    bool forceSnap = false,
    bool disableSnap = false,
    Size pageBounds = inkPage,
  }) {
    final diff = target - origin;
    final length = diff.distance;
    if (length < 1.0) {
      return RulerSnapResult(
        end: target,
        angleDeg: 0.0,
        snapped: false,
        lengthPx: 0.0,
      );
    }

    // Convenção matemática: eixo Y invertido em relação à tela (90° aponta para cima).
    final mathAngleRad = math.atan2(-diff.dy, diff.dx);
    final rawDeg = mathAngleRad * 180.0 / math.pi;

    double finalDeg = rawDeg;
    bool snapped = false;

    if (!disableSnap) {
      if (snapMode == RulerSnapMode.fixed) {
        final fixedRad = fixedAngleDeg * math.pi / 180.0;
        final dir = Offset(math.cos(fixedRad), -math.sin(fixedRad));
        final projectedLen = diff.dx * dir.dx + diff.dy * dir.dy;
        final signedLen = projectedLen < 0 ? -length : length;
        finalDeg = signedLen < 0
            ? ((fixedAngleDeg + 180.0 + 180.0) % 360.0) - 180.0
            : fixedAngleDeg;
        final end = origin + dir * signedLen;
        return RulerSnapResult(
          end: Offset(
            end.dx.clamp(0.0, pageBounds.width),
            end.dy.clamp(0.0, pageBounds.height),
          ),
          angleDeg: finalDeg,
          snapped: true,
          lengthPx: signedLen.abs(),
        );
      }

      final stepDeg = switch (snapMode) {
        RulerSnapMode.step45 => 45.0,
        RulerSnapMode.step15 => 15.0,
        RulerSnapMode.free => forceSnap ? 15.0 : 0.0,
        RulerSnapMode.fixed => 0.0,
      };
      if (stepDeg > 0.0) {
        final nearestDeg = (rawDeg / stepDeg).round() * stepDeg;
        final deltaDeg = (rawDeg - nearestDeg).abs();
        const thresholdDeg = 4.0;
        if (forceSnap || deltaDeg <= thresholdDeg) {
          finalDeg = nearestDeg == -180.0 ? 180.0 : nearestDeg;
          snapped = true;
        }
      }
    }

    final outRad = finalDeg * math.pi / 180.0;
    final end = snapped
        ? origin + Offset(math.cos(outRad), -math.sin(outRad)) * length
        : target;
    final clamped = Offset(
      end.dx.clamp(0.0, pageBounds.width),
      end.dy.clamp(0.0, pageBounds.height),
    );
    return RulerSnapResult(
      end: clamped,
      angleDeg: finalDeg,
      snapped: snapped,
      lengthPx: (clamped - origin).distance,
    );
  }

  /// Mantém compatibilidade com chamadas legadas da régua (default `step45`).
  static Offset snapRulerEnd(
    Offset origin,
    Offset target, {
    bool forceSnap = false,
    RulerSnapMode snapMode = RulerSnapMode.step45,
    double fixedAngleDeg = 0.0,
    bool disableSnap = false,
    Size pageBounds = inkPage,
  }) =>
      computeRulerEnd(
        origin,
        target,
        snapMode: snapMode,
        fixedAngleDeg: fixedAngleDeg,
        forceSnap: forceSnap,
        disableSnap: disableSnap,
        pageBounds: pageBounds,
      ).end;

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
    'opacity': opacity,
    'points': base64Encode(bytes),
  };

  static InkStroke read(Map value) {
    final decoded = base64Decode(value['points'] as String);
    if (decoded.isEmpty || decoded.length % 20 != 0) {
      throw const FormatException('Traço inválido');
    }
    final data = ByteData.sublistView(decoded);
    double at(int i) => data.getFloat32(i, Endian.little);
    final tool = value['tool'] as String;
    final rawOpacity = (value['opacity'] as num?)?.toDouble();
    return InkStroke(
      value['id'] as String,
      tool,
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
      opacity: rawOpacity,
    );
  }

  /// Toda transformação gera um novo ID, preservando imutabilidade por ID no SQLite.
  InkStroke moved(Offset delta) => InkStroke(
        uuid.v4(),
        tool,
        argb,
        width,
        points.map((p) => p.shifted(delta)).toList(),
        opacity: opacity,
      );

  /// Redimensiona o traço em torno de [anchor] preservando pressão e opacidade.
  InkStroke scaled({
    required Offset anchor,
    required double scaleX,
    required double scaleY,
    bool scaleWidth = true,
  }) {
    final avgScale = math.sqrt((scaleX * scaleY).abs());
    final nextWidth = (scaleWidth && !isFill)
        ? (width * avgScale).clamp(1.0, 36.0).toDouble()
        : width;
    final transformed = points
        .map(
          (p) => InkPoint(
            Offset(
              anchor.dx + (p.position.dx - anchor.dx) * scaleX,
              anchor.dy + (p.position.dy - anchor.dy) * scaleY,
            ),
            p.pressure,
            p.tilt,
            p.orientation,
          ),
        )
        .toList(growable: false);
    return InkStroke(
      uuid.v4(),
      tool,
      argb,
      nextWidth,
      transformed,
      opacity: opacity,
    );
  }

  InkStroke recolored(int nextArgb) => InkStroke(
        uuid.v4(),
        tool,
        nextArgb,
        width,
        points,
        opacity: opacity,
      );

  InkStroke resized(double nextWidth) => InkStroke(
        uuid.v4(),
        tool,
        argb,
        nextWidth,
        points,
        opacity: opacity,
      );

  InkStroke withOpacity(double nextOpacity) => InkStroke(
        uuid.v4(),
        tool,
        argb,
        width,
        points,
        opacity: nextOpacity,
      );

  InkStroke duplicated({
    Offset offset = const Offset(20, 20),
    Size pageBounds = inkPage,
  }) {
    final safeDx = offset.dx.clamp(-bounds.left, pageBounds.width - bounds.right);
    final safeDy = offset.dy.clamp(-bounds.top, pageBounds.height - bounds.bottom);
    return moved(Offset(safeDx.toDouble(), safeDy.toDouble()));
  }

  /// Divide o traço removendo pontos dentro do raio da borracha de precisão.
  /// Retorna os sub-traços restantes (vazio se o traço inteiro foi apagado).
  List<InkStroke> erasePointsNear(Offset a, Offset b, double radius) {
    if (isFill) {
      if (geometry.contains(a) || geometry.contains(b)) return const [];
      return [this];
    }
    final hitRadius = radius + width * (marker ? 1.5 : 0.6);
    final area = Rect.fromPoints(a, b).inflate(hitRadius);
    if (!area.overlaps(bounds)) return [this];

    var anyRemoved = false;
    final segments = <List<InkPoint>>[];
    var current = <InkPoint>[];
    for (final pt in points) {
      if (_distance(pt.position, a, b) <= hitRadius) {
        anyRemoved = true;
        if (current.isNotEmpty) {
          segments.add(current);
          current = <InkPoint>[];
        }
      } else {
        current.add(pt);
      }
    }
    if (current.isNotEmpty) segments.add(current);
    if (!anyRemoved) return [this];

    return [
      for (final seg in segments)
        if (seg.isNotEmpty)
          InkStroke(
            uuid.v4(),
            tool,
            argb,
            width,
            seg,
            opacity: opacity,
          ),
    ];
  }

  bool intersects(Rect box) {
    if (!bounds.overlaps(box)) return false;
    if (isFill) {
      if (geometry.contains(box.center) ||
          geometry.contains(box.topLeft) ||
          geometry.contains(box.bottomRight)) {
        return true;
      }
    }
    return box.contains(points.first.position) ||
        touches(box.topLeft, box.topRight, 0.5) ||
        touches(box.topRight, box.bottomRight, 0.5) ||
        touches(box.bottomRight, box.bottomLeft, 0.5) ||
        touches(box.bottomLeft, box.topLeft, 0.5);
  }

  bool touches(Offset a, Offset b, double tolerance) {
    final area = Rect.fromPoints(a, b).inflate(tolerance);
    if (!area.overlaps(bounds)) return false;
    if (isFill && (geometry.contains(a) || geometry.contains(b))) {
      return true;
    }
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

/// Caixa de texto editável e posicionável dentro de um desenho (`1000 × 720`).
class DrawingTextBox {
  const DrawingTextBox({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    this.width = 260.0,
    this.fontSize = 24.0,
    this.colorArgb = 0xFF1D2535,
    this.bold = false,
    this.italic = false,
    this.backgroundArgb,
  });

  final String id;
  final String text;
  final double x;
  final double y;
  final double width;
  final double fontSize;
  final int colorArgb;
  final bool bold;
  final bool italic;
  final int? backgroundArgb;

  DrawingTextBox copyWith({
    String? id,
    String? text,
    double? x,
    double? y,
    double? width,
    double? fontSize,
    int? colorArgb,
    bool? bold,
    bool? italic,
    Object? backgroundArgb = _keepBackground,
  }) {
    return DrawingTextBox(
      id: id ?? this.id,
      text: text ?? this.text,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      fontSize: fontSize ?? this.fontSize,
      colorArgb: colorArgb ?? this.colorArgb,
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      backgroundArgb: identical(backgroundArgb, _keepBackground)
          ? this.backgroundArgb
          : backgroundArgb as int?,
    );
  }

  static const Object _keepBackground = Object();

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'x': x,
        'y': y,
        'w': width,
        'fontSize': fontSize,
        'color': colorArgb,
        if (bold) 'bold': true,
        if (italic) 'italic': true,
        if (backgroundArgb != null) 'bg': backgroundArgb,
      };

  static DrawingTextBox? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String? ?? '').trim();
    final text = raw['text'] as String? ?? '';
    if (id.isEmpty || text.trim().isEmpty) return null;
    return DrawingTextBox(
      id: id,
      text: text,
      x: ((raw['x'] as num?)?.toDouble() ?? 80.0)
          .clamp(0.0, inkPage.width - 40.0)
          .toDouble(),
      y: ((raw['y'] as num?)?.toDouble() ?? 80.0)
          .clamp(0.0, inkPage.height - 24.0)
          .toDouble(),
      width: ((raw['w'] as num?)?.toDouble() ?? 260.0)
          .clamp(80.0, inkPage.width)
          .toDouble(),
      fontSize: ((raw['fontSize'] as num?)?.toDouble() ?? 24.0)
          .clamp(12.0, 72.0)
          .toDouble(),
      colorArgb: (raw['color'] as num?)?.toInt() ?? 0xFF1D2535,
      bold: raw['bold'] == true,
      italic: raw['italic'] == true,
      backgroundArgb: (raw['bg'] as num?)?.toInt(),
    );
  }

  static List<DrawingTextBox> listFromJson(Object? raw) {
    if (raw is! List) return const [];
    final out = <DrawingTextBox>[];
    for (final entry in raw) {
      final parsed = fromJson(entry);
      if (parsed != null) out.add(parsed);
    }
    return List.unmodifiable(out);
  }

  static List<Map<String, dynamic>> listToJson(List<DrawingTextBox> list) =>
      [for (final box in list) box.toJson()];

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DrawingTextBox &&
          other.id == id &&
          other.text == text &&
          other.x == x &&
          other.y == y &&
          other.width == width &&
          other.fontSize == fontSize &&
          other.colorArgb == colorArgb &&
          other.bold == bold &&
          other.italic == italic &&
          other.backgroundArgb == backgroundArgb;

  @override
  int get hashCode => Object.hash(
        id,
        text,
        x,
        y,
        width,
        fontSize,
        colorArgb,
        bold,
        italic,
        backgroundArgb,
      );
}
