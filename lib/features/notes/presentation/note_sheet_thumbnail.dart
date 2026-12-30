import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';
import '../../editor/application/document_mapper.dart';
import '../../editor/application/note_images.dart';
import '../../editor/domain/ink_stroke.dart';
import '../../editor/domain/note_page_config.dart';
import '../../editor/presentation/canvas/page_ink_layer.dart';
import '../../editor/presentation/canvas/paper_background_painter.dart';
import '../../editor/presentation/drawing/drawing_pad.dart';

/// Dados leves de qualquer folha de uma nota (`0..N-1`) usados tanto na
/// galeria visual de folhas quanto nas miniaturas da Central da Matéria.
@immutable
class SheetPreviewData {
  const SheetPreviewData({
    required this.index,
    required this.pageConfig,
    this.title = '',
    this.excerptLines = const [],
    this.searchableText = '',
    this.floatingImages = const [],
    this.floatingDrawings = const [],
    this.pageStrokes = const [],
  });

  final int index;
  final NotePageConfig pageConfig;
  final String title;
  final List<String> excerptLines;
  final String searchableText;
  final List<FloatingImageItem> floatingImages;
  final List<FloatingDrawingItem> floatingDrawings;
  final List<InkStroke> pageStrokes;

  bool get bookmarked => pageConfig.bookmarked;

  int get imageCount => floatingImages.length;
  int get drawingCount =>
      floatingDrawings.length + (pageStrokes.isNotEmpty ? 1 : 0);

  SheetPreviewData copyWith({
    NotePageConfig? pageConfig,
    String? title,
    List<String>? excerptLines,
    String? searchableText,
    List<FloatingImageItem>? floatingImages,
    List<FloatingDrawingItem>? floatingDrawings,
    List<InkStroke>? pageStrokes,
  }) =>
      SheetPreviewData(
        index: index,
        pageConfig: pageConfig ?? this.pageConfig,
        title: title ?? this.title,
        excerptLines: excerptLines ?? this.excerptLines,
        searchableText: searchableText ?? this.searchableText,
        floatingImages: floatingImages ?? this.floatingImages,
        floatingDrawings: floatingDrawings ?? this.floatingDrawings,
        pageStrokes: pageStrokes ?? this.pageStrokes,
      );
}

/// Resumo leve da 1ª folha de uma nota para renderizar miniaturas rápidas na
/// Central da Matéria e na capa padrão da Página Inicial.
@immutable
class NoteThumbnailSnapshot {
  const NoteThumbnailSnapshot({
    required this.noteId,
    required this.pageConfig,
    required this.floatingImages,
    this.floatingDrawings = const [],
    required this.pageStrokes,
    required this.pageCount,
    required this.excerptLines,
  });

  final String noteId;
  final NotePageConfig pageConfig;
  final List<FloatingImageItem> floatingImages;
  final List<FloatingDrawingItem> floatingDrawings;
  final List<InkStroke> pageStrokes;
  final int pageCount;
  final List<String> excerptLines;
}

typedef NoteThumbnailKey = ({String noteId, int updatedAtMs});

String _joinSearchableText(
  String docText,
  List<FloatingImageItem> images,
  List<FloatingDrawingItem> drawings,
) {
  final captions = images
      .map((img) => img.caption.isEmpty ? img.name : '${img.name} ${img.caption}')
      .join(' ');
  final drawingTexts = drawings
      .expand((drw) => drw.textBoxes)
      .map((box) => box.text.trim())
      .where((s) => s.isNotEmpty)
      .join(' ');
  return [docText, captions, drawingTexts]
      .where((s) => s.trim().isNotEmpty)
      .join('\n');
}

final noteThumbnailProvider =
    FutureProvider.family<NoteThumbnailSnapshot?, NoteThumbnailKey>(
  (ref, key) async {
    final db = ref.watch(databaseProvider);
    final rows = await db.noteDao.getBlocksForNote(key.noteId);
    final canvas = DocumentMapper.extractCanvasState(rows);
    final lines = <String>[];
    for (final row in rows) {
      if (DocumentMapper.isCanvasMetaType(row.type)) continue;
      final t = row.plainText.trim();
      if (t.isNotEmpty) {
        lines.add(t);
        if (lines.length >= 6) break;
      }
    }
    return NoteThumbnailSnapshot(
      noteId: key.noteId,
      pageConfig: canvas.pageConfig,
      floatingImages: canvas.floatingImages,
      floatingDrawings: canvas.floatingDrawings,
      pageStrokes: canvas.pageStrokes,
      pageCount: canvas.totalPages,
      excerptLines: List.unmodifiable(lines),
    );
  },
);

/// Carrega todas as folhas de uma nota (`0..N-1`) sob demanda para a galeria
/// visual aberta a partir da Central da Matéria.
final noteAllSheetsProvider =
    FutureProvider.family<List<SheetPreviewData>, NoteThumbnailKey>(
  (ref, key) async {
    final db = ref.watch(databaseProvider);
    final rows = await db.noteDao.getBlocksForNote(key.noteId);
    final note = await db.noteDao.watchNoteById(key.noteId).first;
    final canvas = DocumentMapper.extractCanvasState(rows);

    final page0Lines = <String>[];
    final page0TextBuf = StringBuffer();
    for (final row in rows) {
      if (DocumentMapper.isCanvasMetaType(row.type)) continue;
      final t = row.plainText.trim();
      if (t.isEmpty) continue;
      if (page0Lines.length < 6) page0Lines.add(t);
      if (page0TextBuf.isNotEmpty) page0TextBuf.writeln();
      page0TextBuf.write(t);
    }

    final sheets = <SheetPreviewData>[
      SheetPreviewData(
        index: 0,
        pageConfig: canvas.pageConfig,
        title: note?.title ?? '',
        excerptLines: List.unmodifiable(page0Lines),
        searchableText: _joinSearchableText(
          page0TextBuf.toString(),
          canvas.floatingImages,
          canvas.floatingDrawings,
        ),
        floatingImages: canvas.floatingImages,
        floatingDrawings: canvas.floatingDrawings,
        pageStrokes: canvas.pageStrokes,
      ),
    ];

    for (var i = 0; i < canvas.extraPages.length; i++) {
      final extra = canvas.extraPages[i];
      final rawText =
          DocumentMapper.extractPlainTextFromDocumentJson(extra.documentJson);
      final lines = rawText
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .take(6)
          .toList(growable: false);
      sheets.add(
        SheetPreviewData(
          index: i + 1,
          pageConfig: extra.pageConfig,
          excerptLines: lines,
          searchableText: _joinSearchableText(
            rawText,
            extra.floatingImages,
            extra.floatingDrawings,
          ),
          floatingImages: extra.floatingImages,
          floatingDrawings: extra.floatingDrawings,
          pageStrokes: extra.pageStrokes,
        ),
      );
    }
    return sheets;
  },
);

/// Renderizador vetorial reutilizável de qualquer folha (`SheetPreviewData`).
class SheetVisualThumbnail extends StatelessWidget {
  const SheetVisualThumbnail({
    super.key,
    required this.sheet,
    required this.images,
    this.borderRadius = 10.0,
    this.fit = BoxFit.cover,
  });

  final SheetPreviewData sheet;
  final NoteImages images;
  final double borderRadius;
  final BoxFit fit;

  static const double _previewHeight = 1120.0;

  @override
  Widget build(BuildContext context) {
    final themeSurface = Theme.of(context).colorScheme.surface;
    final cfg = sheet.pageConfig;
    final isDark = cfg.isDarkBackground(themeSurface);
    final fg = cfg.resolveForeground(themeSurface);
    final muted = cfg.resolveMutedForeground(themeSurface);
    final lines = sheet.excerptLines;
    final floating = sheet.floatingImages;
    final floatingDrawings = sheet.floatingDrawings;
    final strokes = sheet.pageStrokes;

    final previewW = cfg.pageWidth;
    final previewH = cfg.orientation == PageOrientation.landscape
        ? 840.0
        : _previewHeight;

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: FittedBox(
          fit: fit,
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: previewW,
            height: previewH,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  painter: PaperBackgroundPainter(
                    config: cfg,
                    themeSurface: themeSurface,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    cfg.paper == DrawingPaperStyle.lined && cfg.showMarginLine
                        ? 86
                        : 44,
                    36,
                    40,
                    32,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (sheet.title.trim().isNotEmpty) ...[
                        Text(
                          sheet.title.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 34,
                            fontWeight: FontWeight.w700,
                            color: fg,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                      for (final line in lines) ...[
                        Text(
                          line,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 22,
                            color: muted,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),
                for (final img in floating)
                  if (img.y < previewH + 120)
                    Positioned(
                      left: img.x,
                      top: img.y,
                      width: img.width,
                      height: img.height,
                      child: Transform.rotate(
                        angle: img.rotation,
                        child: Opacity(
                          opacity: img.opacity,
                          child: FutureBuilder<File>(
                            future: images.file(img.mediaId),
                            builder: (_, fileSnap) {
                              if (!fileSnap.hasData) {
                                return const SizedBox.shrink();
                              }
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(
                                  fileSnap.data!,
                                  fit: BoxFit.fill,
                                  cacheWidth: 320,
                                  errorBuilder: (_, __, ___) =>
                                      const SizedBox.shrink(),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                for (final drw in floatingDrawings)
                  if (drw.x + drw.width > 0 &&
                      drw.x < previewW &&
                      drw.y + drw.height > 0 &&
                      drw.y < previewH + 120)
                    Positioned(
                      left: drw.x,
                      top: drw.y,
                      width: drw.width,
                      height: drw.height,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: drw.hasBorder
                              ? Border.all(
                                  color: Color(drw.borderColorArgb),
                                  width: drw.borderWidth,
                                )
                              : null,
                          boxShadow: drw.hasShadow
                              ? [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.2),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ]
                              : null,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: CustomPaint(
                            painter: InkPagePainter(
                              drw.strokes,
                              paper: drw.paper,
                              backgroundColorArgb: drw.backgroundColorArgb,
                              fallbackIsDark: isDark,
                              textBoxes: drw.textBoxes,
                            ),
                          ),
                        ),
                      ),
                    ),
                if (strokes.isNotEmpty)
                  CustomPaint(
                    painter: _ThumbnailStrokesPainter(
                      strokes: strokes,
                      isDarkBackground: isDark,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Miniatura vetorial + imagens + papel da 1ª folha de uma nota.
class NoteSheetThumbnail extends ConsumerWidget {
  const NoteSheetThumbnail({
    super.key,
    required this.noteId,
    required this.updatedAtMs,
    this.title = '',
    this.previewText = '',
    this.borderRadius = 10.0,
  });

  final String noteId;
  final int updatedAtMs;
  final String title;
  final String previewText;
  final double borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapAsync = ref.watch(
      noteThumbnailProvider((noteId: noteId, updatedAtMs: updatedAtMs)),
    );
    final db = ref.watch(databaseProvider);
    final images = NoteImages(db);

    return snapAsync.when(
      loading: () => ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: const ColoredBox(color: Color(0xFFFFFFFF)),
      ),
      error: (_, __) => ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: const ColoredBox(color: Color(0xFFFFFFFF)),
      ),
      data: (snap) {
        final cfg = snap?.pageConfig ?? const NotePageConfig();
        final lines = snap != null && snap.excerptLines.isNotEmpty
            ? snap.excerptLines
            : (previewText.trim().isNotEmpty
                ? [previewText.trim()]
                : const <String>[]);
        return SheetVisualThumbnail(
          sheet: SheetPreviewData(
            index: 0,
            pageConfig: cfg,
            title: title,
            excerptLines: lines,
            floatingImages: snap?.floatingImages ?? const [],
            floatingDrawings: snap?.floatingDrawings ?? const [],
            pageStrokes: snap?.pageStrokes ?? const [],
          ),
          images: images,
          borderRadius: borderRadius,
        );
      },
    );
  }
}

class _ThumbnailStrokesPainter extends CustomPainter {
  const _ThumbnailStrokesPainter({
    required this.strokes,
    required this.isDarkBackground,
  });

  final List<InkStroke> strokes;
  final bool isDarkBackground;

  @override
  void paint(Canvas canvas, Size size) {
    var minY = double.infinity;
    for (final s in strokes) {
      minY = math.min(minY, s.bounds.top);
    }
    canvas.save();
    if (minY.isFinite && minY > size.height * 0.75) {
      canvas.translate(0, -(minY - 80));
    }
    for (final s in strokes) {
      UnifiedInkStrokesPainter.paintStroke(
        canvas,
        s,
        isDarkBackground: isDarkBackground,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThumbnailStrokesPainter oldDelegate) =>
      oldDelegate.strokes != strokes ||
      oldDelegate.isDarkBackground != isDarkBackground;
}
