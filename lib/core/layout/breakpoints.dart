import 'package:flutter/widgets.dart';

enum ScreenSizeClass { compact, medium, expanded }

/// Breakpoints responsivos conforme o planejamento:
/// Compacto (<600dp: celular), Médio (600–1024dp: tablet), Expandido (>1024dp: desktop).
abstract final class Breakpoints {
  static const double compactMax = 600;
  static const double mediumMax = 1024;

  static ScreenSizeClass of(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return fromWidth(width);
  }

  static ScreenSizeClass fromWidth(double width) {
    if (width < compactMax) return ScreenSizeClass.compact;
    if (width <= mediumMax) return ScreenSizeClass.medium;
    return ScreenSizeClass.expanded;
  }

  static bool isCompact(BuildContext context) =>
      of(context) == ScreenSizeClass.compact;

  static bool isExpanded(BuildContext context) =>
      of(context) == ScreenSizeClass.expanded;
}
