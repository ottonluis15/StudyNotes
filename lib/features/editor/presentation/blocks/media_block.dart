import 'dart:async';
import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../application/note_images.dart';
import '../../application/video_link.dart';
import '../../domain/media_asset_entity.dart';
import 'note_video_player.dart';
import 'snap_height_to_step.dart';

/// Renderizador de blocos de imagem (`study_image`) e vídeo (`study_video`)
/// com redimensionamento (alça lateral e slider), reposicionamento, legenda,
/// player incorporado, modal limpo fora do zoom e marcações de timestamp.
class MediaBlockBuilder extends BlockComponentBuilder {
  MediaBlockBuilder(
    this.editor,
    this.images, {
    super.configuration = const BlockComponentConfiguration(),
    this.lineSpacing,
    this.onDetachImageToCanvas,
  });

  final EditorState editor;
  final NoteImages images;
  final double? lineSpacing;
  final Future<void> Function(Node node)? onDetachImageToCanvas;

  @override
  BlockComponentWidget build(BlockComponentContext context) => _MediaBlock(
        key: context.node.key,
        node: context.node,
        configuration: configuration,
        editor: editor,
        images: images,
        lineSpacing: lineSpacing,
        onDetachImageToCanvas: onDetachImageToCanvas,
      );
}

class _MediaBlock extends BlockComponentStatefulWidget {
  const _MediaBlock({
    super.key,
    required super.node,
    required super.configuration,
    required this.editor,
    required this.images,
    this.lineSpacing,
    this.onDetachImageToCanvas,
  });

  final EditorState editor;
  final NoteImages images;
  final double? lineSpacing;
  final Future<void> Function(Node node)? onDetachImageToCanvas;

  @override
  State<_MediaBlock> createState() => _MediaBlockState();
}

class _MediaBlockState extends State<_MediaBlock> {
  Node get node => widget.node;

  bool _playing = false;
  bool _autoplayOnOpen = false;
  int? _activeSeconds;
  Future<File>? _imageFile;
  Future<MediaAssetEntity?>? _assetMeta;
  double? _draggedWidth;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  void _loadImage() {
    if (node.type == 'study_image') {
      final mediaId = node.attributes['mediaId'] as String? ?? '';
      _imageFile = widget.images.file(mediaId);
      _assetMeta = widget.images.getAsset(mediaId);
    }
  }

  @override
  void didUpdateWidget(_MediaBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.node.attributes['mediaId'] != node.attributes['mediaId']) {
      _loadImage();
    }
    if (oldWidget.node.attributes['url'] != node.attributes['url']) {
      _playing = false;
      _autoplayOnOpen = false;
      _activeSeconds = null;
    }
  }

  Future<void> _change(String action) async {
    final path = node.path;
    final index = path.last;
    final tx = widget.editor.transaction;
    switch (action) {
      case 'remove':
        if (node.parent?.children.length == 1) {
          tx.insertNode(path.next, paragraphNode());
        }
        tx.deleteNode(node);
      case 'up':
      case 'down':
        final target = index + (action == 'up' ? -1 : 1);
        if (target < 0 || target >= (node.parent?.children.length ?? 0)) return;
        // A transação interpreta o destino antes de remover o bloco original.
        tx.moveNode(
          [
            ...path.take(path.length - 1),
            action == 'down' ? target + 1 : target,
          ],
          node,
        );
      case 'detach_free':
        await widget.onDetachImageToCanvas?.call(node);
        return;
      case 'caption':
        await _editCaption();
        return;
      case 'edit_video':
        await _editVideoLink();
        return;
      default:
        tx.updateNode(node, {'align': action});
    }
    await widget.editor.apply(tx);
  }

  Future<void> _commitWidth(double value) async {
    final clamped = value.clamp(0.2, 1.0).toDouble();
    await widget.editor.apply(
      widget.editor.transaction..updateNode(node, {'width': clamped}),
    );
    if (mounted) setState(() => _draggedWidth = null);
  }

  Future<void> _editCaption() async {
    var captionText = node.attributes['caption'] as String? ?? '';
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Legenda da imagem'),
        content: TextFormField(
          initialValue: captionText,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Descreva o diagrama, fórmula ou figura...',
          ),
          onChanged: (v) => captionText = v,
          onFieldSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(captionText.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (updated == null) return;
    await widget.editor.apply(
      widget.editor.transaction..updateNode(node, {'caption': updated}),
    );
  }

  Future<void> _editVideoLink() async {
    var value = node.attributes['url'] as String? ?? '';
    String? error;
    final parsed = await showDialog<VideoLink>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          void submit() {
            final link = VideoLink.parse(value);
            if (link == null) {
              refresh(
                () => error = 'Informe um link válido do YouTube ou Vimeo.',
              );
              return;
            }
            Navigator.of(ctx).pop(link);
          }

          return AlertDialog(
            title: const Text('Editar link do vídeo'),
            content: SizedBox(
              width: 380,
              child: TextFormField(
                initialValue: value,
                autofocus: true,
                keyboardType: TextInputType.url,
                onChanged: (v) {
                  value = v;
                  if (error != null) refresh(() => error = null);
                },
                onFieldSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  labelText: 'Link do YouTube ou Vimeo',
                  errorText: error,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancelar'),
              ),
              FilledButton(onPressed: submit, child: const Text('Salvar')),
            ],
          );
        },
      ),
    );
    if (parsed == null) return;
    await widget.editor.apply(
      widget.editor.transaction
        ..updateNode(node, {'url': parsed.watch.toString()}),
    );
  }

  Future<void> _showBookmarkDialog({VideoBookmark? existing, int? index}) async {
    var timeText = existing != null
        ? existing.formattedTime
        : (_activeSeconds != null && _activeSeconds! > 0
            ? VideoLink.formatTimestamp(_activeSeconds!)
            : '');
    var labelText = existing?.label ?? '';
    String? error;

    final saved = await showDialog<VideoBookmark>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          void submit() {
            final secs = VideoLink.parseTimestamp(timeText);
            if (secs == null) {
              refresh(
                () => error = 'Use um tempo válido (ex.: 01:30, 1:05:10 ou 90).',
              );
              return;
            }
            final label = labelText.trim();
            Navigator.of(ctx).pop(
              VideoBookmark(
                seconds: secs,
                label: label.isEmpty
                    ? 'Marcador ${VideoLink.formatTimestamp(secs)}'
                    : label,
              ),
            );
          }

          return AlertDialog(
            title: Text(
              existing == null ? 'Marcar timestamp' : 'Editar marcação',
            ),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      initialValue: timeText,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: 'Tempo',
                        hintText: 'Ex.: 01:30, 1:05:20 ou 90',
                        prefixIcon: const Icon(LucideIcons.clock, size: 16),
                        errorText: error,
                      ),
                      onChanged: (v) {
                        timeText = v;
                        if (error != null) refresh(() => error = null);
                      },
                      onFieldSubmitted: (_) => submit(),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: labelText,
                      decoration: const InputDecoration(
                        labelText: 'Anotação (opcional)',
                        hintText: 'Ex.: Demonstração da fórmula',
                      ),
                      onChanged: (v) => labelText = v,
                      onFieldSubmitted: (_) => submit(),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancelar'),
              ),
              FilledButton(onPressed: submit, child: const Text('Salvar')),
            ],
          );
        },
      ),
    );
    if (saved == null) return;

    final current = VideoBookmark.listFromJson(node.attributes['bookmarks']);
    final updated = [...current];
    if (index != null && index >= 0 && index < updated.length) {
      updated[index] = saved;
    } else {
      updated.add(saved);
    }
    await widget.editor.apply(
      widget.editor.transaction
        ..updateNode(node, {'bookmarks': VideoBookmark.listToJson(updated)}),
    );
  }

  Future<void> _removeBookmark(int index) async {
    final current = VideoBookmark.listFromJson(node.attributes['bookmarks']);
    if (index < 0 || index >= current.length) return;
    final updated = [...current]..removeAt(index);
    await widget.editor.apply(
      widget.editor.transaction
        ..updateNode(node, {'bookmarks': VideoBookmark.listToJson(updated)}),
    );
  }

  Future<void> _openExternal(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível abrir o navegador.')),
      );
    }
  }

  void _openImagePreview(File file, String title) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (ctx) => Dialog.fullscreen(
          child: Scaffold(
            appBar: AppBar(title: Text(title)),
            body: Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 4.0,
                child: Image.file(file, fit: BoxFit.contain),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildImageContent(BuildContext context) {
    final theme = Theme.of(context);
    final width = _draggedWidth ??
        ((node.attributes['width'] as num?)?.toDouble() ?? 1.0)
            .clamp(0.2, 1.0)
            .toDouble();
    final alignKey = node.attributes['align'] as String? ?? 'center';
    final alignment = switch (alignKey) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };
    final caption = (node.attributes['caption'] as String? ?? '').trim();
    final title = node.attributes['name'] as String? ?? 'Imagem';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth > 0 ? constraints.maxWidth : 400;
            return Align(
              alignment: alignment,
              child: FractionallySizedBox(
                widthFactor: width,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Stack(
                    alignment: alignKey == 'right'
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: FutureBuilder<File>(
                        future: _imageFile,
                        builder: (_, snapshot) {
                          if (snapshot.hasError) {
                            return const Padding(
                              padding: EdgeInsets.all(16),
                              child: Text('Imagem indisponível'),
                            );
                          }
                          if (!snapshot.hasData) {
                            return const LinearProgressIndicator();
                          }
                          final file = snapshot.data!;
                          return InkWell(
                            onTap: () => _openImagePreview(file, title),
                            child: Image.file(
                              file,
                              fit: BoxFit.contain,
                              cacheWidth: 1280,
                              semanticLabel: title,
                              errorBuilder: (_, __, ___) => const Padding(
                                padding: EdgeInsets.all(16),
                                child: Text(
                                  'Imagem indisponível neste dispositivo.',
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    // Alça lateral na borda livre para redimensionar por arraste.
                    Positioned(
                      left: alignKey == 'right' ? 4 : null,
                      right: alignKey == 'right' ? null : 4,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeLeftRight,
                        child: GestureDetector(
                          key: const ValueKey('image-resize-handle'),
                          onHorizontalDragUpdate: (details) {
                            final sign = alignKey == 'right' ? -1.0 : 1.0;
                            final factor = alignKey == 'center' ? 2.0 : 1.0;
                            final next =
                                ((_draggedWidth ?? width) +
                                        (details.delta.dx * sign * factor) /
                                            maxW)
                                    .clamp(0.2, 1.0)
                                    .toDouble();
                            setState(() => _draggedWidth = next);
                          },
                          onHorizontalDragEnd: (_) {
                            final finalWidth = _draggedWidth;
                            if (finalWidth != null) {
                              unawaited(_commitWidth(finalWidth));
                            }
                          },
                          child: Container(
                            width: 14,
                            height: 44,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surface
                                  .withValues(alpha: 0.88),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: theme.colorScheme.outlineVariant,
                              ),
                            ),
                            child: Center(
                              child: Container(
                                width: 3,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.onSurfaceVariant,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                ),
              ),
            );
          },
        ),
        if (caption.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            caption,
            textAlign: switch (alignKey) {
              'left' => TextAlign.left,
              'right' => TextAlign.right,
              _ => TextAlign.center,
            },
            style: theme.textTheme.bodySmall?.copyWith(
              fontStyle: FontStyle.italic,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 4),
        Row(
          children: [
            IconButton(
              tooltip: 'Alinhar à esquerda',
              visualDensity: VisualDensity.compact,
              isSelected: alignKey == 'left',
              icon: const Icon(LucideIcons.alignLeft, size: 15),
              onPressed: () => unawaited(_change('left')),
            ),
            IconButton(
              tooltip: 'Centralizar',
              visualDensity: VisualDensity.compact,
              isSelected: alignKey == 'center',
              icon: const Icon(LucideIcons.alignCenter, size: 15),
              onPressed: () => unawaited(_change('center')),
            ),
            IconButton(
              tooltip: 'Alinhar à direita',
              visualDensity: VisualDensity.compact,
              isSelected: alignKey == 'right',
              icon: const Icon(LucideIcons.alignRight, size: 15),
              onPressed: () => unawaited(_change('right')),
            ),
            Expanded(
              child: Slider(
                value: width,
                min: 0.2,
                max: 1.0,
                divisions: 16,
                semanticFormatterCallback: (v) =>
                    'Largura: ${(v * 100).round()}%',
                onChanged: (v) => setState(() => _draggedWidth = v),
                onChangeEnd: (v) => unawaited(_commitWidth(v)),
              ),
            ),
            Text(
              '${(100 * width).round()}%',
              style: theme.textTheme.labelSmall,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVideoContent(BuildContext context, VideoLink link) {
    final theme = Theme.of(context);
    final effectiveSeconds = _activeSeconds ?? link.seconds;
    final bookmarks = VideoBookmark.listFromJson(node.attributes['bookmarks']);
    final thumbUri = link.thumbnailUri;

    void openExpanded() => unawaited(
          showVideoPlayerModal(
            context,
            link: link.withSeconds(effectiveSeconds),
            onOpenExternal: () =>
                unawaited(_openExternal(link.watchAt(effectiveSeconds))),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_playing) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: NoteVideoPlayer(
                link: link.withSeconds(effectiveSeconds),
                autoplay: _autoplayOnOpen,
                onOpenExternal: () =>
                    unawaited(_openExternal(link.watchAt(effectiveSeconds))),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ] else if (thumbUri != null) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                onTap: openExpanded,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        thumbUri.toString(),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => ColoredBox(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Center(
                            child: Icon(
                              LucideIcons.video,
                              size: 36,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      const ColoredBox(color: Color(0x44000000)),
                      Center(
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: const BoxDecoration(
                            color: Color(0xDD0F172A),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: () => setState(() {
                _playing = !_playing;
                if (!_playing) _autoplayOnOpen = false;
              }),
              icon: Icon(_playing ? Icons.stop : Icons.play_arrow),
              label: Text(_playing ? 'Fechar player' : 'Reproduzir na nota'),
            ),
            TextButton.icon(
              onPressed: openExpanded,
              icon: const Icon(LucideIcons.maximize2, size: 15),
              label: const Text('Expandir player'),
            ),
            OutlinedButton.icon(
              onPressed: () => unawaited(_showBookmarkDialog()),
              icon: const Icon(LucideIcons.bookmarkPlus, size: 15),
              label: const Text('Marcar timestamp'),
            ),
          ],
        ),
        if (bookmarks.isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Marcações de timestamp',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < bookmarks.length; i++)
                GestureDetector(
                  onSecondaryTap: () => unawaited(
                    _showBookmarkDialog(existing: bookmarks[i], index: i),
                  ),
                  onLongPress: () => unawaited(
                    _showBookmarkDialog(existing: bookmarks[i], index: i),
                  ),
                  child: InputChip(
                    visualDensity: VisualDensity.compact,
                    tooltip:
                        'Ir para ${bookmarks[i].formattedTime} (segure ou clique direito para editar)',
                    selected:
                        _playing && effectiveSeconds == bookmarks[i].seconds,
                    avatar: const Icon(LucideIcons.clock, size: 13),
                    label: Text(
                      '${bookmarks[i].formattedTime} · ${bookmarks[i].label}',
                    ),
                    onPressed: () => setState(() {
                      _activeSeconds = bookmarks[i].seconds;
                      _autoplayOnOpen = true;
                      _playing = true;
                    }),
                    onDeleted: () => unawaited(_removeBookmark(i)),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isImage = node.type == 'study_image';
    final link = VideoLink.parse(node.attributes['url'] as String? ?? '');
    final effectiveSeconds = link == null ? 0 : (_activeSeconds ?? link.seconds);
    final canMoveUp = node.path.last > 0;
    final canMoveDown = node.path.last + 1 < (node.parent?.children.length ?? 0);

    final step = widget.lineSpacing;
    final snapToLines = step != null && step > 0;
    final card = Card(
      margin: EdgeInsets.symmetric(vertical: snapToLines ? 4 : 4),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  isImage ? LucideIcons.image : LucideIcons.video,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isImage
                            ? (node.attributes['name'] as String? ?? 'Imagem')
                            : (link == null
                                ? 'Vídeo indisponível'
                                : '${link.provider}'
                                    '${effectiveSeconds == 0 ? '' : ' · ${VideoLink.formatTimestamp(effectiveSeconds)}'}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge,
                      ),
                      if (isImage)
                        FutureBuilder<MediaAssetEntity?>(
                          future: _assetMeta,
                          builder: (_, snap) {
                            final meta = snap.data;
                            if (meta == null) return const SizedBox.shrink();
                            final dims =
                                meta.widthPx != null && meta.heightPx != null
                                    ? '${meta.widthPx}×${meta.heightPx} · '
                                    : '';
                            return Text(
                              '$dims${meta.formattedSize}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
                if (link != null)
                  IconButton(
                    tooltip: 'Abrir no navegador',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.open_in_new, size: 18),
                    onPressed: () =>
                        unawaited(_openExternal(link.watchAt(effectiveSeconds))),
                  ),
                PopupMenuButton<String>(
                  tooltip: 'Opções do bloco',
                  onSelected: _change,
                  itemBuilder: (_) => [
                    if (isImage) ...[
                      if (widget.onDetachImageToCanvas != null)
                        const PopupMenuItem(
                          value: 'detach_free',
                          child: Text('Soltar livre na folha'),
                        ),
                      const PopupMenuItem(
                        value: 'caption',
                        child: Text('Editar legenda'),
                      ),
                      const PopupMenuItem(
                        value: 'left',
                        child: Text('Alinhar à esquerda'),
                      ),
                      const PopupMenuItem(
                        value: 'center',
                        child: Text('Centralizar'),
                      ),
                      const PopupMenuItem(
                        value: 'right',
                        child: Text('Alinhar à direita'),
                      ),
                    ] else
                      const PopupMenuItem(
                        value: 'edit_video',
                        child: Text('Editar link do vídeo'),
                      ),
                    PopupMenuItem(
                      value: 'up',
                      enabled: canMoveUp,
                      child: const Text('Mover para cima'),
                    ),
                    PopupMenuItem(
                      value: 'down',
                      enabled: canMoveDown,
                      child: const Text('Mover para baixo'),
                    ),
                    const PopupMenuItem(
                      value: 'remove',
                      child: Text('Remover bloco'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (isImage)
              _buildImageContent(context)
            else if (link != null)
              _buildVideoContent(context, link),
          ],
        ),
      ),
    );
    if (snapToLines) {
      return SnapHeightToStep(step: step, child: card);
    }
    return card;
  }
}
