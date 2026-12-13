import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/layout/breakpoints.dart';
import '../../../core/widgets/empty_state.dart';
import '../../notes/domain/note_entity.dart';
import '../../notes/presentation/notes_providers.dart';
import '../../settings/presentation/settings_providers.dart';
import '../../tags/presentation/tag_picker_dialog.dart';
import '../application/document_mapper.dart';
import '../application/note_autosave.dart';
import '../application/note_images.dart';
import '../domain/ink_stroke.dart';
import '../export/export_actions.dart';
import '../export/export_note.dart';
import '../export/markdown_export.dart';
import '../export/pdf_export.dart';
import 'blocks/code_block_component.dart';
import 'blocks/drawing_block.dart';
import 'blocks/media_block.dart';
import 'editor_shortcuts.dart';
import 'editor_toolbar.dart';
import 'media_actions.dart';

/// Página dedicada para edição de nota em telas móveis (layout empilhado).
class NoteEditorPage extends StatelessWidget {
  const NoteEditorPage({super.key, required this.noteId});

  final String noteId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: NoteEditorPane(noteId: noteId, showBackButton: true),
      ),
    );
  }
}

/// Painel do editor rico com salvamento automático (debounce 600ms + flush ao
/// trocar de nota ou suspender/fechar o aplicativo).
class NoteEditorPane extends ConsumerStatefulWidget {
  const NoteEditorPane({
    super.key,
    required this.noteId,
    this.showBackButton = false,
  });

  final String noteId;
  final bool showBackButton;

  @override
  ConsumerState<NoteEditorPane> createState() => _NoteEditorPaneState();
}

class _NoteEditorPaneState extends ConsumerState<NoteEditorPane>
    with WidgetsBindingObserver {
  EditorState? _editorState;
  StreamSubscription<Object?>? _txSubscription;
  final TextEditingController _titleController = TextEditingController();
  final FocusNode _titleFocusNode = FocusNode();
  late final NoteWrites _writes;
  late final Set<Future<void> Function()> _saveCallbacks;
  late final _blocksSave = NoteAutosave(
    const Duration(milliseconds: 600),
    _writes,
    _refreshSaveStatus,
  );
  late final _titleSave = NoteAutosave(
    const Duration(milliseconds: 500),
    _writes,
    _refreshSaveStatus,
  );

  bool _loading = true;
  bool _exporting = false;
  bool _closing = false;
  String? _loadError;
  String? _loadedNoteId;

  SaveStatus get _saveStatus {
    final statuses = [_blocksSave.status, _titleSave.status];
    if (statuses.contains(SaveStatus.error)) return SaveStatus.error;
    if (statuses.contains(SaveStatus.saving)) return SaveStatus.saving;
    return SaveStatus.saved;
  }

  void _refreshSaveStatus() {
    if (!_closing && mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _writes = ref.read(noteWritesProvider);
    _saveCallbacks = ref.read(editorSaveCallbacksProvider);
    _saveCallbacks.add(_flushForBackup);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadNote(widget.noteId));
  }

  @override
  void didUpdateWidget(covariant NoteEditorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.noteId != widget.noteId) {
      unawaited(_switchNote(widget.noteId));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_flushPendingSaves());
    }
  }

  @override
  void dispose() {
    _saveCallbacks.remove(_flushForBackup);
    WidgetsBinding.instance.removeObserver(this);
    _closing = true;
    unawaited(_flushPendingSaves());
    _blocksSave.dispose();
    _titleSave.dispose();
    unawaited(_txSubscription?.cancel());
    _editorState?.dispose();
    _titleController.dispose();
    _titleFocusNode.dispose();
    super.dispose();
  }

  Future<void> _flushForBackup() async {
    await _flushPendingSaves();
    if (_saveStatus == SaveStatus.error) {
      throw StateError('O editor tem alterações que não foram salvas.');
    }
  }

  Future<void> _switchNote(String newNoteId) async {
    await _flushPendingSaves();
    if (!mounted || widget.noteId != newNoteId) return;
    await _loadNote(newNoteId);
  }

  Future<void> _flushPendingSaves() async {
    // Inicia ambas as gravações antes que dispose libere o documento e os timers.
    await Future.wait([_titleSave.flush(), _blocksSave.flush()]);
  }

  Future<void> _loadNote(String noteId) async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    await _txSubscription?.cancel();
    if (!mounted || widget.noteId != noteId) return;
    _editorState?.dispose();
    _editorState = null;

    try {
      final dao = ref.read(databaseProvider).noteDao;
      await _writes.waitFor(noteId);
      if (!mounted || widget.noteId != noteId) return;
      final note = await dao.watchNoteById(noteId).first;
      if (!mounted || widget.noteId != noteId) return;
      if (note == null) {
        setState(() {
          _loading = false;
          _loadError = 'Nota não encontrada ou removida.';
        });
        return;
      }

      final blocks = await dao.getBlocksForNote(noteId);
      if (!mounted || widget.noteId != noteId) return;

      final editorState = EditorState(
        document: DocumentMapper.fromBlockRows(blocks),
      );
      _titleController.text = note.title;
      _loadedNoteId = noteId;

      _txSubscription = editorState.transactionStream.listen((event) {
        if (event.$1 != TransactionTime.after) return;
        _scheduleSaveBlocks(noteId, editorState);
      });

      setState(() {
        _editorState = editorState;
        _loading = false;
        _titleSave.status = SaveStatus.saved;
        _blocksSave.status = SaveStatus.saved;
      });
    } catch (e) {
      if (mounted && widget.noteId == noteId) {
        setState(() {
          _loading = false;
          _loadError = 'Erro ao abrir nota: $e';
        });
      }
    }
  }

  Future<void> _export(ExportFormat format) async {
    if (_exporting) return;
    final id = widget.noteId;
    final db = ref.read(databaseProvider);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _exporting = true);
    try {
      await _flushForBackup();
      final snapshot = await ExportNote.load(db, NoteImages(db), id);
      final file = format == ExportFormat.pdf
          ? await exportPdf(snapshot)
          : exportMarkdown(snapshot);
      if (!mounted || widget.noteId != id) return;
      final path = await saveExportFile(
        file,
        dialogTitle: 'Salvar nota exportada',
      );
      if (path != null && mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Nota exportada.')),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Falha ao exportar a nota: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _scheduleSaveTitle(String value) {
    final noteId = _loadedNoteId;
    if (noteId == null) return;
    final dao = ref.read(databaseProvider).noteDao;
    _titleSave.schedule(noteId, () => () => dao.updateNoteTitle(noteId, value));
  }

  void _scheduleSaveBlocks(String noteId, EditorState editorState) {
    final dao = ref.read(databaseProvider).noteDao;
    _blocksSave.schedule(noteId, () {
      final mapped = DocumentMapper.toBlockWriteModels(editorState.document);
      return () => dao.saveNoteBlocks(
            noteId: noteId,
            blocks: mapped.blocks,
            previewText: mapped.previewText,
          );
    });
  }

  Future<void> _removeTag(NoteEntity note, String tagId) async {
    final updated =
        note.tags.where((t) => t.id != tagId).map((t) => t.id).toSet();
    try {
      await ref.read(tagRepositoryProvider).setNoteTags(
            noteId: note.id,
            tagIds: updated,
          );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao remover tag: $e')),
        );
      }
    }
  }

  Future<void> _moveToTrash(NoteEntity note) async {
    final repo = ref.read(noteRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _flushPendingSaves();
      await repo.moveToTrash(note.id);
      ref.read(selectedNoteIdProvider.notifier).state = null;
      if (widget.showBackButton && mounted) {
        Navigator.of(context).pop();
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text('Nota "${note.title}" movida para a lixeira.'),
          action: SnackBarAction(
            label: 'Desfazer',
            onPressed: () => unawaited(repo.restoreFromTrash(note.id)),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Erro ao mover nota para a lixeira: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null || _editorState == null) {
      return EmptyState(
        icon: LucideIcons.fileWarning,
        title: 'Não foi possível abrir a nota',
        subtitle: _loadError ?? 'Selecione outra nota na lista.',
        actionLabel: 'Tentar novamente',
        onAction: () => unawaited(_loadNote(widget.noteId)),
      );
    }

    final theme = Theme.of(context);
    final isCompact = Breakpoints.isCompact(context);
    final focusMode = ref.watch(focusModeProvider);
    final fontSize = ref.watch(editorFontSizeProvider);
    final noteAsync = ref.watch(noteByIdProvider(widget.noteId));
    ref.listen<AsyncValue<NoteEntity?>>(noteByIdProvider(widget.noteId),
        (_, next) {
      final updatedTitle = next.valueOrNull?.title;
      if (updatedTitle != null &&
          _titleSave.status == SaveStatus.saved &&
          !_titleFocusNode.hasFocus &&
          updatedTitle != _titleController.text) {
        _titleController.text = updatedTitle;
      }
    });

    final note = noteAsync.valueOrNull;
    final editorState = _editorState!;
    final images = NoteImages(ref.read(databaseProvider));
    final media = EditorMediaActions(context, editorState, images);
    final mediaBuilder = MediaBlockBuilder(editorState, images);
    final toolbar = EditorToolbar(
      editorState: editorState,
      mediaMenu: media.menu,
      onInsertDrawing: () => media.insert(Node(type: drawingNodeType)),
    );
    final horizontalPad = isCompact ? 16.0 : 32.0;

    return Column(
      children: [
        _EditorHeaderBar(
          note: note,
          saveStatus: _saveStatus,
          onRetry: _flushPendingSaves,
          showBackButton: widget.showBackButton,
          isCompact: isCompact,
          focusMode: focusMode,
          onBack: () async {
            await _flushPendingSaves();
            if (context.mounted && _saveStatus == SaveStatus.saved) {
              await Navigator.of(context).maybePop();
            }
          },
          onToggleFocus: () =>
              ref.read(focusModeProvider.notifier).state = !focusMode,
          onManageTags: note == null
              ? null
              : () => showTagPickerDialog(
                    context,
                    noteId: note.id,
                    initialSelectedIds: note.tags.map((t) => t.id).toSet(),
                  ),
          onTogglePin: note == null
              ? null
              : () async {
                  try {
                    await ref.read(noteRepositoryProvider).togglePinNote(
                          note.id,
                          isPinned: !note.isPinned,
                        );
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Erro ao atualizar nota: $e')),
                      );
                    }
                  }
                },
          onExport: note == null || _exporting ? null : _export,
          onDuplicate: note == null
              ? null
              : () async {
                  try {
                    await _flushPendingSaves();
                    final copyId = await ref
                        .read(noteRepositoryProvider)
                        .duplicateNote(note.id);
                    if (!context.mounted) return;
                    ref.read(selectedNoteIdProvider.notifier).state = copyId;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Nota duplicada.')),
                    );
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Erro ao duplicar nota: $e')),
                      );
                    }
                  }
                },
          onDelete: note == null ? null : () => _moveToTrash(note),
        ),
        if (!isCompact) toolbar,
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPad,
                      14,
                      horizontalPad,
                      4,
                    ),
                    child: TextField(
                      controller: _titleController,
                      focusNode: _titleFocusNode,
                      style: theme.textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                      maxLines: 2,
                      minLines: 1,
                      decoration: const InputDecoration(
                        hintText: 'Título da nota',
                        filled: false,
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                      onChanged: _scheduleSaveTitle,
                    ),
                  ),
                  if (note != null)
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: horizontalPad,
                        vertical: 4,
                      ),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ...note.tags.map((tag) {
                            return InputChip(
                              visualDensity: VisualDensity.compact,
                              avatar: CircleAvatar(
                                backgroundColor:
                                    SubjectPalette.parseHex(tag.colorHex),
                                radius: 4,
                              ),
                              label: Text('#${tag.name}'),
                              onDeleted: () => unawaited(
                                _removeTag(note, tag.id),
                              ),
                            );
                          }),
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            avatar: const Icon(LucideIcons.tag, size: 13),
                            label: const Text('+ Tag'),
                            onPressed: () => showTagPickerDialog(
                              context,
                              noteId: note.id,
                              initialSelectedIds:
                                  note.tags.map((t) => t.id).toSet(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: media.dropArea(
                      AppFlowyEditor(
                        editorState: editorState,
                        editorStyle: _buildEditorStyle(
                          theme,
                          isCompact,
                          fontSize,
                          horizontalPad,
                        ),
                        blockComponentBuilders: {
                          ...standardBlockComponentBuilderMap,
                          'study_image': mediaBuilder,
                          'study_video': mediaBuilder,
                          drawingNodeType: DrawingBlockBuilder(editorState),
                          CodeBlockKeys.type: CodeBlockComponentBuilder(
                            editorState: editorState,
                          ),
                        },
                        characterShortcutEvents: studyEditorCharacterShortcuts,
                        commandShortcutEvents:
                            studyEditorCommandShortcuts(media.shortcuts),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (isCompact) toolbar,
      ],
    );
  }

  EditorStyle _buildEditorStyle(
    ThemeData theme,
    bool isCompact,
    double fontSize,
    double hPad,
  ) {
    final textConfig = TextStyleConfiguration(
      text: TextStyle(
        fontSize: fontSize,
        height: 1.55,
        color: theme.colorScheme.onSurface,
      ),
      bold: const TextStyle(fontWeight: FontWeight.w700),
      italic: const TextStyle(fontStyle: FontStyle.italic),
      underline: const TextStyle(decoration: TextDecoration.underline),
      strikethrough: const TextStyle(decoration: TextDecoration.lineThrough),
      code: TextStyle(
        fontFamily: 'monospace',
        fontSize: fontSize - 1.5,
        color: theme.colorScheme.primary,
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
      ),
      href: TextStyle(
        color: theme.colorScheme.primary,
        decoration: TextDecoration.underline,
      ),
    );
    final padding = EdgeInsets.symmetric(horizontal: hPad, vertical: 12);
    return isCompact
        ? EditorStyle.mobile(
            padding: padding,
            cursorColor: theme.colorScheme.primary,
            selectionColor: theme.colorScheme.primary.withValues(alpha: 0.25),
            textStyleConfiguration: textConfig,
          )
        : EditorStyle.desktop(
            padding: padding,
            cursorColor: theme.colorScheme.primary,
            selectionColor: theme.colorScheme.primary.withValues(alpha: 0.22),
            textStyleConfiguration: textConfig,
          );
  }
}

class _EditorHeaderBar extends StatelessWidget {
  const _EditorHeaderBar({
    required this.note,
    required this.saveStatus,
    required this.onRetry,
    required this.showBackButton,
    required this.isCompact,
    required this.focusMode,
    required this.onBack,
    required this.onToggleFocus,
    required this.onManageTags,
    required this.onTogglePin,
    required this.onExport,
    required this.onDuplicate,
    required this.onDelete,
  });

  final NoteEntity? note;
  final SaveStatus saveStatus;
  final VoidCallback onRetry;
  final bool showBackButton;
  final bool isCompact;
  final bool focusMode;
  final VoidCallback onBack;
  final VoidCallback onToggleFocus;
  final VoidCallback? onManageTags;
  final VoidCallback? onTogglePin;
  final ValueChanged<ExportFormat>? onExport;
  final VoidCallback? onDuplicate;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subjectColor = note != null
        ? SubjectPalette.parseHex(note!.subjectColorHex)
        : theme.colorScheme.primary;
    final (label, icon, color) = switch (saveStatus) {
      SaveStatus.saving => (
          'Salvando...',
          LucideIcons.loader,
          theme.colorScheme.primary,
        ),
      SaveStatus.saved => (
          'Salvo localmente',
          LucideIcons.check,
          theme.colorScheme.onSurfaceVariant,
        ),
      SaveStatus.error => (
          'Erro ao salvar',
          LucideIcons.triangleAlert,
          theme.colorScheme.error,
        ),
    };

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      color: theme.colorScheme.surface,
      child: Row(
        children: [
          if (showBackButton)
            IconButton(
              icon: const Icon(LucideIcons.arrowLeft, size: 19),
              onPressed: onBack,
            ),
          if (!isCompact)
            IconButton(
              tooltip: focusMode
                  ? 'Sair do modo foco (Ctrl+\\)'
                  : 'Modo foco (Ctrl+\\)',
              icon: Icon(
                focusMode
                    ? LucideIcons.panelLeftOpen
                    : LucideIcons.panelLeftClose,
                size: 18,
              ),
              onPressed: onToggleFocus,
            ),
          if (note != null) ...[
            CircleAvatar(radius: 4, backgroundColor: subjectColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                note!.subjectName,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ] else
            const Spacer(),
          if (saveStatus == SaveStatus.error)
            IconButton(
              tooltip: 'Tentar salvar novamente',
              icon: Icon(Icons.refresh, color: color, size: 18),
              onPressed: onRetry,
            )
          else
            Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            flex: 2,
            child: Tooltip(
              message: label,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: color),
              ),
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(LucideIcons.ellipsisVertical, size: 18),
            onSelected: (v) {
              switch (v) {
                case 'tags':
                  onManageTags?.call();
                case 'pin':
                  onTogglePin?.call();
                case 'pdf':
                  onExport?.call(ExportFormat.pdf);
                case 'markdown':
                  onExport?.call(ExportFormat.markdown);
                case 'duplicate':
                  onDuplicate?.call();
                case 'delete':
                  onDelete?.call();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'tags', child: Text('Gerenciar tags')),
              PopupMenuItem(
                value: 'pin',
                child: Text(note?.isPinned == true ? 'Desafixar' : 'Fixar nota'),
              ),
              PopupMenuItem(
                value: 'pdf',
                enabled: onExport != null,
                child: const Text('Exportar PDF'),
              ),
              PopupMenuItem(
                value: 'markdown',
                enabled: onExport != null,
                child: const Text('Exportar Markdown'),
              ),
              const PopupMenuItem(
                value: 'duplicate',
                child: Text('Duplicar nota'),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Text('Mover para lixeira'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
