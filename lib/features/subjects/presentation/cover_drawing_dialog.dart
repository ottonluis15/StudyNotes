import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../core/layout/breakpoints.dart';
import '../../editor/application/note_images.dart';
import '../../editor/domain/ink_stroke.dart';
import '../../editor/domain/note_page_config.dart';
import '../../editor/presentation/canvas/ink_floating_toolbar.dart';
import '../../editor/presentation/canvas/page_ink_layer.dart';
import '../../editor/presentation/canvas/paper_background_painter.dart';
import '../domain/subject_cover.dart';
import '../domain/subject_entity.dart';

/// Abre o menu para personalizar a capa de uma matéria:
/// - Desenhar capa no estúdio (pincéis + balde + fundo personalizável)
/// - Escolher imagem da galeria / arquivo
/// - Voltar para a capa padrão (primeira nota criada)
Future<void> showSubjectCoverPickerSheet(
  BuildContext context,
  WidgetRef ref,
  SubjectEntity subject,
) async {
  final store = ref.read(subjectCoverStoreProvider);
  final current = await store.getCover(subject.id);
  if (!context.mounted) return;

  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                const Icon(LucideIcons.image, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Capa de "${subject.name}"',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(LucideIcons.penTool),
            title: const Text('Desenhar capa personalizada'),
            subtitle: const Text('Crie um desenho com pincéis, cores e balde.'),
            onTap: () => Navigator.of(ctx).pop('draw'),
          ),
          ListTile(
            leading: const Icon(LucideIcons.imagePlus),
            title: const Text('Escolher imagem'),
            subtitle: const Text('Selecione uma imagem da galeria ou arquivo.'),
            onTap: () => Navigator.of(ctx).pop('image'),
          ),
          ListTile(
            leading: const Icon(LucideIcons.sparkles),
            title: const Text('Usar capa padrão (1ª nota criada)'),
            subtitle: const Text(
              'Mostra automaticamente a miniatura da primeira nota desta matéria.',
            ),
            trailing: current.kind == SubjectCoverKind.auto
                ? const Icon(LucideIcons.check, size: 18)
                : null,
            onTap: () => Navigator.of(ctx).pop('auto'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );

  if (choice == null || !context.mounted) return;

  try {
    if (choice == 'auto') {
      await store.saveCover(subject.id, const SubjectCover.auto());
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Capa restaurada para a 1ª nota.')),
        );
      }
      return;
    }

    if (choice == 'image') {
      final bytesAndName = await _pickCoverImageBytes();
      if (bytesAndName == null || !context.mounted) return;
      final images = NoteImages(ref.read(databaseProvider));
      final mediaId = await images.import(bytesAndName.$1, bytesAndName.$2);
      await store.saveCover(subject.id, SubjectCover.image(mediaId));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Capa personalizada com imagem salva.')),
        );
      }
      return;
    }

    if (choice == 'draw') {
      final drawn = await showDialog<SubjectCover>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _CoverDrawingDialog(
          subjectName: subject.name,
          initialCover: current,
        ),
      );
      if (drawn == null || !context.mounted) return;
      await store.saveCover(subject.id, drawn);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Capa desenhada salva.')),
        );
      }
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível atualizar a capa: $e')),
      );
    }
  }
}

Future<(Uint8List, String)?> _pickCoverImageBytes() async {
  final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  if (isMobile) {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
    );
    if (picked == null) return null;
    return (await picked.readAsBytes(), picked.name);
  }
  final result = await FilePicker.platform.pickFiles(
    type: FileType.image,
    withData: true,
  );
  final file = result?.files.singleOrNull;
  if (file == null) return null;
  final bytes =
      file.bytes ?? (file.path == null ? null : await File(file.path!).readAsBytes());
  if (bytes == null) return null;
  return (bytes, file.name);
}

class _CoverDrawingDialog extends StatefulWidget {
  const _CoverDrawingDialog({
    required this.subjectName,
    required this.initialCover,
  });

  final String subjectName;
  final SubjectCover initialCover;

  @override
  State<_CoverDrawingDialog> createState() => _CoverDrawingDialogState();
}

class _CoverDrawingDialogState extends State<_CoverDrawingDialog> {
  late final PageInkController _controller;
  late NotePageConfig _pageConfig;

  @override
  void initState() {
    super.initState();
    final isDrawing = widget.initialCover.kind == SubjectCoverKind.drawing;
    _controller = PageInkController(
      initialStrokes: isDrawing ? widget.initialCover.strokes : const [],
    );
    _pageConfig = isDrawing
        ? widget.initialCover.drawingPageConfig
        : const NotePageConfig(
            paper: DrawingPaperStyle.blank,
            backgroundColorArgb: 0xFFFFFFFF,
            pageHeight: kCoverCanvasHeight,
          );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openBackgroundPicker() async {
    await showPaperSettingsSheet(
      context,
      current: _pageConfig,
      onChanged: (next) => setState(
        () => _pageConfig = next.copyWith(pageHeight: kCoverCanvasHeight),
      ),
      onAddPageSpace: () {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCompact = Breakpoints.isCompact(context);
    final isDarkBg = _pageConfig.isDarkBackground(theme.colorScheme.surface);
    const bounds = Size(kCoverCanvasWidth, kCoverCanvasHeight);

    final toolbar = InkFloatingToolbar(
      controller: _controller,
      isCompact: isCompact,
      pageBounds: bounds,
      onOpenPaperSettings: _openBackgroundPicker,
    );

    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Cancelar',
            icon: const Icon(LucideIcons.x),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(
            'Desenhar capa · ${widget.subjectName}',
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              tooltip: 'Cor de fundo da capa',
              icon: const Icon(LucideIcons.notebookText),
              onPressed: _openBackgroundPicker,
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).pop(
                    SubjectCover.drawing(
                      backgroundColorArgb: _pageConfig
                          .resolveBackground(theme.colorScheme.surface)
                          .toARGB32(),
                      paper: _pageConfig.paper,
                      strokes: _controller.strokes,
                    ),
                  );
                },
                icon: const Icon(LucideIcons.check, size: 16),
                label: const Text('Salvar capa'),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            if (!isCompact) toolbar,
            Expanded(
              child: ColoredBox(
                color: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.6),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: FittedBox(
                      fit: BoxFit.contain,
                      child: Container(
                        width: kCoverCanvasWidth,
                        height: kCoverCanvasHeight,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CustomPaint(
                              painter: PaperBackgroundPainter(
                                config: _pageConfig,
                                themeSurface: theme.colorScheme.surface,
                              ),
                            ),
                            PageInkLayer(
                              controller: _controller,
                              mode: CanvasEditorMode.draw,
                              pageWidth: kCoverCanvasWidth,
                              pageHeight: kCoverCanvasHeight,
                              isDarkBackground: isDarkBg,
                              onQuickShapeMessage: (msg) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    SnackBar(
                                      duration:
                                          const Duration(milliseconds: 1100),
                                      content: Text(msg),
                                    ),
                                  );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (isCompact) toolbar,
          ],
        ),
      ),
    );
  }
}
