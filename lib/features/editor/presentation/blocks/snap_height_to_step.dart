import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Ajusta a altura de layout para um múltiplo inteiro exato de [step],
/// mantendo as linhas de texto abaixo do bloco perfeitamente alinhadas às
/// pautas do papel (em qualquer fonte, escala ou quantidade de linhas).
class SnapHeightToStep extends SingleChildRenderObjectWidget {
  const SnapHeightToStep({
    super.key,
    required this.step,
    required super.child,
  });

  final double step;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderSnapHeightToStep(step: step);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderSnapHeightToStep renderObject,
  ) {
    renderObject.step = step;
  }
}

class RenderSnapHeightToStep extends RenderProxyBox {
  RenderSnapHeightToStep({required double step}) : _step = step;

  double _step;
  double get step => _step;
  set step(double value) {
    if (_step == value) return;
    _step = value;
    markNeedsLayout();
  }

  double _verticalOffset() {
    final c = child;
    if (c == null) return 0.0;
    final diff = size.height - c.size.height;
    return diff > 0 ? diff / 2.0 : 0.0;
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : null;
    c.layout(
      width != null
          ? BoxConstraints(
              minWidth: width,
              maxWidth: width,
            )
          : constraints.loosen(),
      parentUsesSize: true,
    );
    final childHeight = c.size.height;
    final snappedHeight = _step > 0
        ? (childHeight / _step).ceil().clamp(1, 100000) * _step
        : childHeight;
    size = constraints.constrain(Size(c.size.width, snappedHeight));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    context.paintChild(c, offset + Offset(0.0, _verticalOffset()));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    final dy = _verticalOffset();
    return result.addWithPaintOffset(
      offset: Offset(0.0, dy),
      position: position,
      hitTest: (r, transformed) => c.hitTest(r, position: transformed),
    );
  }
}
