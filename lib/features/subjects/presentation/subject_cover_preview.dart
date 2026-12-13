import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../editor/application/note_images.dart';
import '../../editor/presentation/canvas/page_ink_layer.dart';
import '../../editor/presentation/canvas/paper_background_painter.dart';
import '../../notes/presentation/note_sheet_thumbnail.dart';
import '../domain/subject_cover.dart';
import '../domain/subject_entity.dart';

/// Renderiza a capa visual de uma matéria na Página Inicial:
/// - **Personalizada (imagem)**: exibe a foto/ilustração escolhida.
/// - **Personalizada (desenho)**: renderiza os traços vetoriais feitos pelo usuário.
/// - **Padrão (auto)**: exibe a miniatura real da primeira nota criada na matéria
///   (ou capa estilizada com cor e ícone quando ainda não há notas).
class SubjectCoverPreview extends ConsumerWidget {
  const SubjectCoverPreview({
    super.key,
    required this.subject,
    this.borderRadius = 12.0,
  });

  final SubjectEntity subject;
  final double borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = ref.watch(subjectCoverProvider(subject.id)).valueOrNull ??
        const SubjectCover.auto();
    final firstNote =
        ref.watch(subjectFirstNoteProvider(subject.id)).valueOrNull;
    final db = ref.watch(databaseProvider);
    final images = NoteImages(db);
    final subjectColor = SubjectPalette.parseHex(subject.colorHex);
    final themeSurface = Theme.of(context).colorScheme.surface;

    Widget content;
    switch (cover.kind) {
      case SubjectCoverKind.image:
        content = FutureBuilder<File>(
          future: images.file(cover.mediaId!),
          builder: (_, snap) {
            if (!snap.hasData) {
              return _FallbackNotebookCover(
                subject: subject,
                color: subjectColor,
              );
            }
            return Image.file(
              snap.data!,
              fit: BoxFit.cover,
              cacheWidth: 640,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, __, ___) => _FallbackNotebookCover(
                subject: subject,
                color: subjectColor,
              ),
            );
          },
        );
      case SubjectCoverKind.drawing:
        final cfg = cover.drawingPageConfig;
        final isDark = cfg.isDarkBackground(themeSurface);
        content = FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: kCoverCanvasWidth,
            height: kCoverCanvasHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  painter: PaperBackgroundPainter(
                    config: cfg,
                    themeSurface: themeSurface,
                  ),
                ),
                CustomPaint(
                  painter: UnifiedInkStrokesPainter(
                    strokes: cover.strokes,
                    isDarkBackground: isDark,
                  ),
                ),
              ],
            ),
          ),
        );
      case SubjectCoverKind.auto:
        if (firstNote != null) {
          content = NoteSheetThumbnail(
            noteId: firstNote.noteId,
            updatedAtMs: firstNote.updatedAtMs,
            title: firstNote.title,
            previewText: firstNote.previewText,
            borderRadius: borderRadius,
          );
        } else {
          content = _FallbackNotebookCover(
            subject: subject,
            color: subjectColor,
          );
        }
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          content,
          // Faixa discreta de lombada à esquerda para visual de caderno.
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 7,
            child: ColoredBox(color: subjectColor.withValues(alpha: 0.9)),
          ),
        ],
      ),
    );
  }
}

class _FallbackNotebookCover extends StatelessWidget {
  const _FallbackNotebookCover({
    required this.subject,
    required this.color,
  });

  final SubjectEntity subject;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [
                  color.withValues(alpha: 0.32),
                  color.withValues(alpha: 0.14),
                ]
              : [
                  color.withValues(alpha: 0.22),
                  color.withValues(alpha: 0.08),
                ],
        ),
      ),
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.18),
            shape: BoxShape.circle,
          ),
          child: Icon(
            SubjectPalette.iconFor(subject.iconKey),
            color: color,
            size: 32,
          ),
        ),
      ),
    );
  }
}
