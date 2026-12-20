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

  static const double _previewHeight = 1120.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapAsync = ref.watch(
      noteThumbnailProvider((noteId: noteId, updatedAtMs: updatedAtMs)),
    );
    final db = ref.watch(databaseProvider);
    final images = NoteImages(db);
    final themeSurface = Theme.of(context).colorScheme.surface;

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: snapAsync.when(
          loading: () => const ColoredBox(color: Color(0xFFFFFFFF)),
          error: (_, __) => const ColoredBox(color: Color(0xFFFFFFFF)),
          data: (snap) {
            final cfg = snap?.pageConfig ?? const NotePageConfig();
            final isDark = cfg.isDarkBackground(themeSurface);
            final fg = cfg.resolveForeground(themeSurface);
            final muted = cfg.resolveMutedForeground(themeSurface);
            final lines = snap != null && snap.excerptLines.isNotEmpty
                ? snap.excerptLines
                : (previewText.trim().isNotEmpty ? [previewText.trim()] : const <String>[]);
            final floating = snap?.floatingImages ?? const <FloatingImageItem>[];
            final floatingDrawings =
                snap?.floatingDrawings ?? const <FloatingDrawingItem>[];
            final strokes = snap?.pageStrokes ?? const <InkStroke>[];

            final previewW = cfg.pageWidth;
            final previewH = cfg.orientation == PageOrientation.landscape
                ? 840.0
                : _previewHeight;
            return FittedBox(
              fit: BoxFit.cover,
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
                        cfg.paper == DrawingPaperStyle.lined &&
                                cfg.showMarginLine
                            ? 86
                            : 44,
                        36,
                        40,
                        32,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (title.trim().isNotEmpty) ...[
                            Text(
                              title.trim(),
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
                      if (img.y < _previewHeight + 120)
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
                                        color:
                                            Colors.black.withValues(alpha: 0.2),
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
            );
          },
        ),
      ),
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
    // Se os traços estiverem mais abaixo na folha, ajusta suavemente o recorte
    // apenas se todos começarem abaixo da metade da folha.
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
