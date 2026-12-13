import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';

import '../domain/ink_stroke.dart';

typedef _ReadAxes = int Function(double, double);

/// Captura e normaliza eventos de caneta stylus (mobile/tablet) e mesa
/// digitalizadora (Wacom, Huion, XP-Pen no desktop), complementando os eixos
/// nativos via FFI (`study_pen_axes`) e identificando toques acidentais de palma.
class PenInput {
  static final _ReadAxes? _read = _load();

  /// Limiares conservadores para detectar contato amplo de palma em telas touch.
  static const double palmRadiusThreshold = 22.0;
  static const double palmSizeThreshold = 0.18;

  static _ReadAxes? _load() {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) {
      return null;
    }
    try {
      return DynamicLibrary.process()
          .lookupFunction<Int32 Function(Double, Double), _ReadAxes>(
        'study_pen_axes',
      );
    } on ArgumentError {
      return null;
    }
  }

  /// Indica se um evento `touch` apresenta área de contato compatível com a palma
  /// da mão apoiada na tela (rejeitado mesmo com o modo dedo ativado).
  static bool isLikelyPalm(PointerEvent e) {
    if (e.kind != PointerDeviceKind.touch) return false;
    if (e.radiusMajor >= palmRadiusThreshold) return true;
    if (e.size >= palmSizeThreshold) return true;
    return false;
  }

  /// Converte um [PointerEvent] em amostra normalizada [InkPoint] (pressão em
  /// `[0, 1]`, inclinação em `[0, pi/2]` e orientação em radianos), identificando
  /// uso de caneta/mesa e borracha invertida.
  static ({InkPoint point, bool pen, bool eraser}) sample(
    PointerEvent e,
    Offset position,
    double dpr,
  ) {
    var pen = e.kind == PointerDeviceKind.stylus ||
        e.kind == PointerDeviceKind.invertedStylus;
    var eraser = e.kind == PointerDeviceKind.invertedStylus;
    final range = e.pressureMax - e.pressureMin;
    var pressure = pen && range > 0
        ? ((e.pressure - e.pressureMin) / range).clamp(0.0, 1.0)
        : 0.55;
    var tilt = pen ? e.tilt.abs().clamp(0.0, math.pi / 2) : 0.0;
    var orientation = pen ? e.orientation : 0.0;

    if (pen || e.kind == PointerDeviceKind.mouse) {
      final packed =
          _read?.call(e.position.dx * dpr, e.position.dy * dpr) ?? -1;
      if (packed >= 0) {
        pen = true;
        eraser = eraser || ((packed >> 27) & 1) == 1;
        final p = packed & 2047;
        if (p < 1024) pressure = p / 1023;
        final x = math.tan((((packed >> 11) & 255) - 90) * math.pi / 180);
        final y = math.tan((((packed >> 19) & 255) - 90) * math.pi / 180);
        tilt = math.atan(math.sqrt(x * x + y * y));
        orientation = math.atan2(y, x);
      }
    }

    return (
      point: InkPoint(position, pressure, tilt, orientation),
      pen: pen,
      eraser: eraser,
    );
  }
}
