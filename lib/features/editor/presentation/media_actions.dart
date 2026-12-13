import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pasteboard/pasteboard.dart';

import '../application/note_images.dart';
import '../application/video_link.dart';

/// Ações de inserção de mídia no editor: galeria, câmera (mobile), seletor de
/// arquivos, arrastar/soltar, colar da área de transferência (desktop) e vídeo.
class EditorMediaActions {
  EditorMediaActions(
    this.context,
    this.editor,
    this.images, {
    this.onInsertFloatingImage,
  });

  final BuildContext context;
  final EditorState editor;
  final NoteImages images;

  /// Quando definido (folha unificada), novas imagens entram soltas/livres na
  /// página em vez de presas como blocos lineares no fluxo de texto.
  final Future<void> Function(
    String mediaId,
    String name,
    int? widthPx,
    int? heightPx,
  )? onInsertFloatingImage;

  bool get active => context.mounted && !editor.isDisposed;

  static bool get desktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  void message(String text) {
    if (active) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> insert(Node node) async {
    if (!active) return;
    final root = editor.document.root;
    final selection = editor.selection?.end.path;
    final index = selection == null || selection.isEmpty
        ? root.children.length
        : (selection.first + 1).clamp(0, root.children.length);
    final tx = editor.transaction
      ..insertNodes(
        [index],
        [
          node,
          if (index == root.children.length ||
              root.children[index].delta == null)
            paragraphNode(),
        ],
      );
    tx.afterSelection = Selection.collapsed(Position(path: [index + 1]));
    await editor.apply(tx);
  }

  Future<void> _fromBytes(List<int> rawBytes, String name) async {
    final bytes = rawBytes is Uint8List ? rawBytes : Uint8List.fromList(rawBytes);
    if (bytes.length > NoteImages.maxBytes) {
      throw const FormatException('Escolha uma imagem de até 32 MB.');
    }
    final id = await images.import(bytes, name);
    if (onInsertFloatingImage != null) {
      final asset = await images.getAsset(id);
      await onInsertFloatingImage!(id, name, asset?.widthPx, asset?.heightPx);
      return;
    }
    await insert(
      Node(
        type: 'study_image',
        attributes: {'mediaId': id, 'name': name},
      ),
    );
  }

  Future<void> _fromFile(XFile file) async {
    if (await file.length() > NoteImages.maxBytes) {
      throw const FormatException('Escolha uma imagem de até 32 MB.');
    }
    await _fromBytes(await file.readAsBytes(), file.name);
  }

  Future<void> pick(ImageSource source) async {
    try {
      if (desktop && source == ImageSource.gallery) {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.image,
          allowMultiple: true,
          withData: true,
        );
        if (result == null || !active) return;
        for (final file in result.files) {
          if (!active) return;
          final bytes = file.bytes ??
              (file.path != null ? await File(file.path!).readAsBytes() : null);
          if (bytes == null) continue;
          await _fromBytes(bytes, file.name);
        }
        return;
      }

      final file = await ImagePicker().pickImage(
        source: source,
        requestFullMetadata: false,
      );
      if (file != null && active) await _fromFile(file);
    } catch (e) {
      message('Falha ao inserir a imagem: $e');
    }
  }

  Future<void> paste({bool fallbackToText = false}) async {
    try {
      final data = await Pasteboard.image;
      if (!active) return;
      if (data != null && data.isNotEmpty) {
        await _fromBytes(data, 'Imagem colada');
        return;
      }
      final paths = await Pasteboard.files();
      if (paths.isNotEmpty && active) {
        var inserted = 0;
        for (final path in paths) {
          if (!active) return;
          await _fromFile(XFile(path));
          inserted++;
        }
        if (inserted > 0) return;
      }
    } catch (e) {
      if (!fallbackToText) {
        message('Falha ao colar imagem: $e');
        return;
      }
    }
    if (!active) return;
    if (fallbackToText) {
      pasteCommand.handler(editor);
    } else {
      message('Copie uma imagem antes de colar.');
    }
  }

  Widget dropArea(Widget child) {
    if (!desktop) return child;
    return _EditorDropZone(
      onDropFiles: (files) async {
        for (final file in files) {
          if (!active) return;
          final bookmark = file.extraAppleBookmark;
          var scopedAccess = false;
          try {
            if (Platform.isMacOS && bookmark != null) {
              scopedAccess = await DesktopDrop.instance
                  .startAccessingSecurityScopedResource(bookmark: bookmark);
            }
            await _fromFile(file);
          } catch (e) {
            message('Falha ao inserir ${file.name}: $e');
          } finally {
            if (scopedAccess && bookmark != null) {
              await DesktopDrop.instance
                  .stopAccessingSecurityScopedResource(bookmark: bookmark);
            }
          }
        }
      },
      child: child,
    );
  }

  List<CommandShortcutEvent> get shortcuts => !desktop
      ? standardCommandShortcutEvents
      : [
          CommandShortcutEvent(
            key: 'study-paste',
            getDescription: () => 'Colar',
            command: 'ctrl+v',
            macOSCommand: 'cmd+v',
            handler: (_) {
              unawaited(paste(fallbackToText: true));
              return KeyEventResult.handled;
            },
          ),
          ...standardCommandShortcutEvents.where((s) => s != pasteCommand),
        ];

  Future<void> video() async {
    var value = '';
    String? error;
    final link = await showDialog<VideoLink>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          void submit() {
            final parsed = VideoLink.parse(value);
            if (parsed == null) {
              refresh(
                () => error = 'Informe um link válido do YouTube ou Vimeo.',
              );
              return;
            }
            Navigator.pop(ctx, parsed);
          }

          return AlertDialog(
            title: const Text('Inserir vídeo'),
            content: SizedBox(
              width: 380,
              child: TextField(
                autofocus: true,
                keyboardType: TextInputType.url,
                onChanged: (s) {
                  value = s;
                  if (error != null) refresh(() => error = null);
                },
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  labelText: 'Link do YouTube ou Vimeo',
                  hintText: 'https://youtu.be/...?t=1m30s',
                  helperText:
                      'Aceita timestamp inicial no link (?t=1m30s ou #t=72s).',
                  errorText: error,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              FilledButton(onPressed: submit, child: const Text('Inserir')),
            ],
          );
        },
      ),
    );
    if (link != null) {
      await insert(
        Node(
          type: 'study_video',
          attributes: {'url': link.watch.toString()},
        ),
      );
    }
  }

  Widget get menu => PopupMenuButton<String>(
        tooltip: 'Inserir mídia',
        icon: const Icon(Icons.add_photo_alternate_outlined),
        onSelected: (action) async {
          switch (action) {
            case 'image':
              await pick(ImageSource.gallery);
            case 'camera':
              await pick(ImageSource.camera);
            case 'paste':
              await paste();
            case 'video':
              await video();
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'image', child: Text('Escolher imagem')),
          if (!desktop)
            const PopupMenuItem(value: 'camera', child: Text('Tirar foto')),
          if (desktop)
            const PopupMenuItem(value: 'paste', child: Text('Colar imagem')),
          const PopupMenuItem(value: 'video', child: Text('Inserir vídeo')),
        ],
      );
}

class _EditorDropZone extends StatefulWidget {
  const _EditorDropZone({
    required this.onDropFiles,
    required this.child,
  });

  final Future<void> Function(List<DropItem> files) onDropFiles;
  final Widget child;

  @override
  State<_EditorDropZone> createState() => _EditorDropZoneState();
}

class _EditorDropZoneState extends State<_EditorDropZone> {
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) {
        setState(() => _dragging = false);
        unawaited(widget.onDropFiles(details.files));
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_dragging)
            IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color:
                      theme.colorScheme.primaryContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: theme.colorScheme.primary,
                    width: 2,
                  ),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.imagePlus,
                        size: 36,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Solte a imagem para inserir na nota',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
