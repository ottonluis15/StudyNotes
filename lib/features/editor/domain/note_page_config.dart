import 'dart:ui';

import 'package:flutter/foundation.dart' show immutable;

import 'ink_stroke.dart';

/// Dimensões lógicas fixas da folha unificada (garantem alinhamento idêntico
/// entre Windows, macOS, Linux, Android e iOS independentemente da janela).
const double kUnifiedPageWidth = 860.0;
const double kUnifiedPageMinHeight = 1180.0;
const double kUnifiedLandscapeWidth = 1180.0;
const double kUnifiedLandscapeMinHeight = 860.0;

const String pageConfigBlockType = 'page_config';
const String pageSheetBlockType = 'page_sheet';
const String canvasImageBlockType = 'canvas_image';
const String canvasDrawingBlockType = 'canvas_drawing';
const String pageInkBlockType = 'page_ink';

/// Orientação da folha (Retrato / Paisagem).
enum PageOrientation {
  portrait('portrait', 'Retrato'),
  landscape('landscape', 'Paisagem');

  const PageOrientation(this.key, this.label);

  final String key;
  final String label;

  static PageOrientation fromKey(Object? raw) =>
      raw == 'landscape' ? landscape : portrait;
}

/// Modos de interação da folha unificada.
enum CanvasEditorMode {
  text('Texto'),
  draw('Desenhar'),
  objects('Mover');

  const CanvasEditorMode(this.label);
  final String label;
}

/// Modo de exibição quando a nota possui múltiplas folhas.
enum PageLayoutMode {
  single('Individual'),
  vertical('Uma embaixo da outra'),
  sideBySide('Lado a lado');

  const PageLayoutMode(this.label);
  final String label;
}

/// Opções predefinidas de cor de fundo para a folha da nota.
@immutable
class PageBackgroundPreset {
  const PageBackgroundPreset({
    required this.key,
    required this.label,
    required this.argb,
  });

  final String key;
  final String label;

  /// `null` indica "Seguir o tema do aplicativo".
  final int? argb;

  static const List<PageBackgroundPreset> presets = [
    PageBackgroundPreset(key: 'white', label: 'Branco papel', argb: 0xFFFFFFFF),
    PageBackgroundPreset(key: 'cream', label: 'Creme caderno', argb: 0xFFFDFBF2),
    PageBackgroundPreset(key: 'gray', label: 'Cinza suave', argb: 0xFFF3F4F6),
    PageBackgroundPreset(key: 'blue', label: 'Azul suave', argb: 0xFFEFF6FF),
    PageBackgroundPreset(key: 'green', label: 'Verde suave', argb: 0xFFF0FDF4),
    PageBackgroundPreset(key: 'dark', label: 'Quadro escuro', argb: 0xFF181C24),
    PageBackgroundPreset(key: 'theme', label: 'Seguir tema', argb: null),
  ];
}

/// Configuração persistida da folha de papel de uma nota.
@immutable
class NotePageConfig {
  const NotePageConfig({
    this.paper = DrawingPaperStyle.blank,
    this.backgroundColorArgb = 0xFFFFFFFF,
    this.followTheme = false,
    this.lineSpacing = 32.0,
    this.showMarginLine = true,
    this.pageHeight = kUnifiedPageMinHeight,
    this.orientation = PageOrientation.portrait,
    this.bookmarked = false,
  });

  final DrawingPaperStyle paper;

  /// Cor ARGB da folha quando [followTheme] é `false` (padrão: branco papel).
  final int backgroundColorArgb;
  final bool followTheme;
  final double lineSpacing;
  final bool showMarginLine;
  final double pageHeight;
  final PageOrientation orientation;
  final bool bookmarked;

  double get pageWidth => orientation == PageOrientation.landscape
      ? kUnifiedLandscapeWidth
      : kUnifiedPageWidth;

  double get minPageHeight => orientation == PageOrientation.landscape
      ? kUnifiedLandscapeMinHeight
      : kUnifiedPageMinHeight;

  Color resolveBackground(Color themeSurface) =>
      followTheme ? themeSurface : Color(backgroundColorArgb);

  bool isDarkBackground(Color themeSurface) =>
      resolveBackground(themeSurface).computeLuminance() < 0.42;

  Color resolveForeground(Color themeSurface) =>
      isDarkBackground(themeSurface)
          ? const Color(0xFFF1F5F9)
          : const Color(0xFF1B202A);

  Color resolveMutedForeground(Color themeSurface) =>
      isDarkBackground(themeSurface)
          ? const Color(0xFF94A3B8)
          : const Color(0xFF64748B);

  NotePageConfig copyWith({
    DrawingPaperStyle? paper,
    int? backgroundColorArgb,
    bool? followTheme,
    double? lineSpacing,
    bool? showMarginLine,
    double? pageHeight,
    PageOrientation? orientation,
    bool? bookmarked,
  }) {
    return NotePageConfig(
      paper: paper ?? this.paper,
      backgroundColorArgb: backgroundColorArgb ?? this.backgroundColorArgb,
      followTheme: followTheme ?? this.followTheme,
      lineSpacing: lineSpacing ?? this.lineSpacing,
      showMarginLine: showMarginLine ?? this.showMarginLine,
      pageHeight: pageHeight ?? this.pageHeight,
      orientation: orientation ?? this.orientation,
      bookmarked: bookmarked ?? this.bookmarked,
    );
  }

  /// Alterna entre Retrato e Paisagem ajustando a altura padrão da folha de
  /// forma natural (preserva alturas expandidas manualmente).
  NotePageConfig withOrientation(PageOrientation next) {
    if (next == orientation) return this;
    final nextHeight = next == PageOrientation.landscape
        ? (pageHeight <= kUnifiedPageMinHeight + 20
            ? kUnifiedLandscapeMinHeight
            : pageHeight.clamp(kUnifiedLandscapeMinHeight, 24000.0))
        : (pageHeight < kUnifiedPageMinHeight
            ? kUnifiedPageMinHeight
            : pageHeight.clamp(kUnifiedPageMinHeight, 24000.0));
    return copyWith(orientation: next, pageHeight: nextHeight);
  }

  Map<String, dynamic> toJson() => {
        'paper': paper.key,
        'bgColor': backgroundColorArgb,
        'followTheme': followTheme,
        'lineSpacing': lineSpacing,
        'showMargin': showMarginLine,
        'pageHeight': pageHeight,
        'orientation': orientation.key,
        if (bookmarked) 'bookmarked': true,
      };

  static NotePageConfig fromJson(Map<String, dynamic> map) {
    final bg = (map['bgColor'] as num?)?.toInt();
    final follow = map['followTheme'] == true;
    final orientation = PageOrientation.fromKey(map['orientation']);
    final minH = orientation == PageOrientation.landscape
        ? kUnifiedLandscapeMinHeight
        : kUnifiedPageMinHeight;
    final spacing =
        ((map['lineSpacing'] as num?)?.toDouble() ?? 32.0).clamp(20.0, 56.0);
    final height =
        ((map['pageHeight'] as num?)?.toDouble() ?? minH).clamp(minH, 24000.0);
    return NotePageConfig(
      paper: DrawingPaperStyle.fromKey(map['paper']),
      backgroundColorArgb: bg ?? 0xFFFFFFFF,
      followTheme: follow,
      lineSpacing: spacing,
      showMarginLine: map['showMargin'] != false,
      pageHeight: height,
      orientation: orientation,
      bookmarked: map['bookmarked'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotePageConfig &&
          other.paper == paper &&
          other.backgroundColorArgb == backgroundColorArgb &&
          other.followTheme == followTheme &&
          other.lineSpacing == lineSpacing &&
          other.showMarginLine == showMarginLine &&
          other.pageHeight == pageHeight &&
          other.orientation == orientation &&
          other.bookmarked == bookmarked;

  @override
  int get hashCode => Object.hash(
        paper,
        backgroundColorArgb,
        followTheme,
        lineSpacing,
        showMarginLine,
        pageHeight,
        orientation,
        bookmarked,
      );
}

/// Imagem livre posicionada em coordenadas lógicas da folha (`kUnifiedPageWidth`).
@immutable
class FloatingImageItem {
  const FloatingImageItem({
    required this.id,
    required this.mediaId,
    required this.name,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0.0,
    this.zIndex = 0,
    this.locked = false,
    this.opacity = 1.0,
    this.caption = '',
  });

  final String id;
  final String mediaId;
  final String name;
  final double x;
  final double y;
  final double width;
  final double height;

  /// Rotação em radianos em torno do centro da imagem.
  final double rotation;
  final int zIndex;
  final bool locked;
  final double opacity;
  final String caption;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  FloatingImageItem copyWith({
    String? id,
    String? mediaId,
    String? name,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    int? zIndex,
    bool? locked,
    double? opacity,
    String? caption,
  }) {
    return FloatingImageItem(
      id: id ?? this.id,
      mediaId: mediaId ?? this.mediaId,
      name: name ?? this.name,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      rotation: rotation ?? this.rotation,
      zIndex: zIndex ?? this.zIndex,
      locked: locked ?? this.locked,
      opacity: opacity ?? this.opacity,
      caption: caption ?? this.caption,
    );
  }

  Map<String, dynamic> toJson() => {
        'mediaId': mediaId,
        'name': name,
        'x': x,
        'y': y,
        'w': width,
        'h': height,
        'rotation': rotation,
        'zIndex': zIndex,
        'locked': locked,
        'opacity': opacity,
        'caption': caption,
      };

  static FloatingImageItem? fromBlock(String id, Map<String, dynamic> map) {
    final mediaId = map['mediaId'] as String?;
    if (mediaId == null || mediaId.isEmpty) return null;
    final w = ((map['w'] as num?)?.toDouble() ?? 320.0)
        .clamp(48.0, kUnifiedLandscapeWidth - 40.0);
    final h = ((map['h'] as num?)?.toDouble() ?? 220.0).clamp(48.0, 1200.0);
    return FloatingImageItem(
      id: id,
      mediaId: mediaId,
      name: (map['name'] as String? ?? 'Imagem').trim(),
      x: ((map['x'] as num?)?.toDouble() ?? 40.0)
          .clamp(0.0, kUnifiedLandscapeWidth - 32.0),
      y: ((map['y'] as num?)?.toDouble() ?? 160.0).clamp(0.0, 24000.0),
      width: w,
      height: h,
      rotation: (map['rotation'] as num?)?.toDouble() ?? 0.0,
      zIndex: (map['zIndex'] as num?)?.toInt() ?? 0,
      locked: map['locked'] == true,
      opacity: ((map['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 1.0),
      caption: (map['caption'] as String? ?? '').trim(),
    );
  }
}

/// Caixa de desenho livre posicionada em coordenadas lógicas da folha.
/// Ao ficar fora do fluxo de texto, nunca desalinha as linhas pautadas, e pode
/// ser posicionada em qualquer lugar da mesa (inclusive fora da folha).
@immutable
class FloatingDrawingItem {
  const FloatingDrawingItem({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.zIndex = 0,
    this.locked = false,
    this.paper = DrawingPaperStyle.blank,
    this.backgroundColorArgb = 0xFFFFFFFF,
    this.hasShadow = false,
    this.hasBorder = true,
    this.borderColorArgb = 0xFFCBD5E1,
    this.borderWidth = 1.5,
    this.strokes = const [],
    this.textBoxes = const [],
  });

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final int zIndex;
  final bool locked;
  final DrawingPaperStyle paper;
  final int backgroundColorArgb;
  final bool hasShadow;
  final bool hasBorder;
  final int borderColorArgb;
  final double borderWidth;
  final List<InkStroke> strokes;
  final List<DrawingTextBox> textBoxes;

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  FloatingDrawingItem copyWith({
    String? id,
    double? x,
    double? y,
    double? width,
    double? height,
    int? zIndex,
    bool? locked,
    DrawingPaperStyle? paper,
    int? backgroundColorArgb,
    bool? hasShadow,
    bool? hasBorder,
    int? borderColorArgb,
    double? borderWidth,
    List<InkStroke>? strokes,
    List<DrawingTextBox>? textBoxes,
  }) {
    return FloatingDrawingItem(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      zIndex: zIndex ?? this.zIndex,
      locked: locked ?? this.locked,
      paper: paper ?? this.paper,
      backgroundColorArgb: backgroundColorArgb ?? this.backgroundColorArgb,
      hasShadow: hasShadow ?? this.hasShadow,
      hasBorder: hasBorder ?? this.hasBorder,
      borderColorArgb: borderColorArgb ?? this.borderColorArgb,
      borderWidth: borderWidth ?? this.borderWidth,
      strokes: strokes ?? this.strokes,
      textBoxes: textBoxes ?? this.textBoxes,
    );
  }

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'w': width,
        'h': height,
        'zIndex': zIndex,
        'locked': locked,
        'paper': paper.key,
        'bgColor': backgroundColorArgb,
        'hasShadow': hasShadow,
        'hasBorder': hasBorder,
        'borderColor': borderColorArgb,
        'borderWidth': borderWidth,
        if (textBoxes.isNotEmpty)
          'textBoxes': DrawingTextBox.listToJson(textBoxes),
      };

  static FloatingDrawingItem? fromBlock(String id, Map<String, dynamic> map) {
    final w = ((map['w'] as num?)?.toDouble() ?? 360.0)
        .clamp(120.0, kUnifiedLandscapeWidth * 2.0);
    final h = ((map['h'] as num?)?.toDouble() ?? 260.0).clamp(90.0, 1600.0);
    final strokes = <InkStroke>[];
    for (final raw in map['ink'] as List? ?? const []) {
      if (raw is Map) {
        try {
          strokes.add(InkStroke.read(raw));
        } catch (_) {}
      }
    }
    return FloatingDrawingItem(
      id: id,
      x: ((map['x'] as num?)?.toDouble() ?? 40.0).clamp(-4000.0, 6000.0),
      y: ((map['y'] as num?)?.toDouble() ?? 160.0).clamp(-4000.0, 24000.0),
      width: w,
      height: h,
      zIndex: (map['zIndex'] as num?)?.toInt() ?? 0,
      locked: map['locked'] == true,
      paper: DrawingPaperStyle.fromKey(map['paper']),
      backgroundColorArgb: (map['bgColor'] as num?)?.toInt() ?? 0xFFFFFFFF,
      hasShadow: map['hasShadow'] == true,
      hasBorder: map['hasBorder'] is bool ? map['hasBorder'] as bool : true,
      borderColorArgb: (map['borderColor'] as num?)?.toInt() ?? 0xFFCBD5E1,
      borderWidth:
          ((map['borderWidth'] as num?)?.toDouble() ?? 1.5).clamp(1.0, 6.0),
      strokes: List.unmodifiable(strokes),
      textBoxes: DrawingTextBox.listFromJson(map['textBoxes']),
    );
  }
}

/// Folha adicional (Folha 2, Folha 3, ...) dentro da mesma nota.
@immutable
class NotePageSheet {
  const NotePageSheet({
    required this.id,
    required this.inkBlockId,
    this.pageConfig = const NotePageConfig(),
    this.floatingImages = const [],
    this.floatingDrawings = const [],
    this.pageStrokes = const [],
    this.documentJson,
  });

  final String id;
  final String inkBlockId;
  final NotePageConfig pageConfig;
  final List<FloatingImageItem> floatingImages;
  final List<FloatingDrawingItem> floatingDrawings;
  final List<InkStroke> pageStrokes;

  /// Documento serializado do AppFlowyEditor pertencente a esta folha extra.
  final Map<String, dynamic>? documentJson;

  NotePageSheet copyWith({
    NotePageConfig? pageConfig,
    List<FloatingImageItem>? floatingImages,
    List<FloatingDrawingItem>? floatingDrawings,
    List<InkStroke>? pageStrokes,
    Map<String, dynamic>? documentJson,
  }) {
    return NotePageSheet(
      id: id,
      inkBlockId: inkBlockId,
      pageConfig: pageConfig ?? this.pageConfig,
      floatingImages: floatingImages ?? this.floatingImages,
      floatingDrawings: floatingDrawings ?? this.floatingDrawings,
      pageStrokes: pageStrokes ?? this.pageStrokes,
      documentJson: documentJson ?? this.documentJson,
    );
  }
}

/// Estado agregado da folha unificada de uma nota (Folha 1 + folhas adicionais)
/// para persistência junto aos blocos de texto em `note_blocks` e `drawing_strokes`.
@immutable
class NoteCanvasDocumentState {
  const NoteCanvasDocumentState({
    required this.configBlockId,
    required this.inkBlockId,
    this.pageConfig = const NotePageConfig(),
    this.floatingImages = const [],
    this.floatingDrawings = const [],
    this.pageStrokes = const [],
    this.extraPages = const [],
  });

  final String configBlockId;
  final String inkBlockId;
  final NotePageConfig pageConfig;
  final List<FloatingImageItem> floatingImages;
  final List<FloatingDrawingItem> floatingDrawings;
  final List<InkStroke> pageStrokes;
  final List<NotePageSheet> extraPages;

  int get totalPages => 1 + extraPages.length;

  NotePageConfig pageConfigAt(int index) =>
      index <= 0 ? pageConfig : extraPages[index - 1].pageConfig;

  List<FloatingImageItem> floatingImagesAt(int index) =>
      index <= 0 ? floatingImages : extraPages[index - 1].floatingImages;

  List<FloatingDrawingItem> floatingDrawingsAt(int index) =>
      index <= 0 ? floatingDrawings : extraPages[index - 1].floatingDrawings;

  List<InkStroke> pageStrokesAt(int index) =>
      index <= 0 ? pageStrokes : extraPages[index - 1].pageStrokes;

  NoteCanvasDocumentState copyWith({
    NotePageConfig? pageConfig,
    List<FloatingImageItem>? floatingImages,
    List<FloatingDrawingItem>? floatingDrawings,
    List<InkStroke>? pageStrokes,
    List<NotePageSheet>? extraPages,
  }) {
    return NoteCanvasDocumentState(
      configBlockId: configBlockId,
      inkBlockId: inkBlockId,
      pageConfig: pageConfig ?? this.pageConfig,
      floatingImages: floatingImages ?? this.floatingImages,
      floatingDrawings: floatingDrawings ?? this.floatingDrawings,
      pageStrokes: pageStrokes ?? this.pageStrokes,
      extraPages: extraPages ?? this.extraPages,
    );
  }
}
