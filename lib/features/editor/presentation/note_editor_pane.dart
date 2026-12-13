import 'dart:async';
import 'dart:math' as math;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/app_theme.dart';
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
import '../domain/note_page_config.dart';
import '../export/export_actions.dart';
import '../export/export_note.dart';
import '../export/markdown_export.dart';
import '../export/pdf_export.dart';
import 'blocks/code_block_component.dart';
import 'blocks/drawing_block.dart';
import 'blocks/media_block.dart';
import 'canvas/floating_image_layer.dart';
import 'canvas/ink_floating_toolbar.dart';
import 'canvas/page_ink_layer.dart';
import 'canvas/paper_background_painter.dart';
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

/// Painel do editor unificado: folha de papel personalizável + texto rico +
/// imagens livres (arrastar/redimensionar/rotacionar) + tinta livre sobre toda
/// a página (estilo Procreate/Krita enxuto), com zoom/pan responsivo para
/// Desktop e Mobile/Android.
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
  static const Uuid _uuid = Uuid();

  EditorState? _editorState;
  StreamSubscription<Object?>? _txSubscription;
  final TextEditingController _titleController = TextEditingController();
  final FocusNode _titleFocusNode = FocusNode();
  final TransformationController _viewportController =
      TransformationController();
  final PageInkController _inkController = PageInkController();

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

  NoteCanvasDocumentState _canvasState = NoteCanvasDocumentState(
    configBlockId: _uuid.v7(),
    inkBlockId: _uuid.v7(),
  );
  CanvasEditorMode _mode = CanvasEditorMode.text;
  String? _selectedFloatingImageId;

  bool _loading = true;
  bool _exporting = false;
  bool _closing = false;
  String? _loadError;
  String? _loadedNoteId;

  double _lastViewportWidth = 0;
  double _currentScale = 1.0;
  bool _viewportInitialized = false;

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
    _inkController.onStrokesCommitted = _onPageStrokesChanged;
    _viewportController.addListener(_onViewportChanged);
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
    _viewportController.removeListener(_onViewportChanged);
    _viewportController.dispose();
    _inkController.dispose();
    super.dispose();
  }

  void _onViewportChanged() {
    final nextScale = _viewportController.value.getMaxScaleOnAxis();
    if ((nextScale - _currentScale).abs() > 0.01 && mounted) {
      setState(() => _currentScale = nextScale);
    }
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
    await Future.wait([_titleSave.flush(), _blocksSave.flush()]);
  }

  Future<void> _loadNote(String noteId) async {
    setState(() {
      _loading = true;
      _loadError = null;
      _selectedFloatingImageId = null;
      _viewportInitialized = false;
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

      final canvas = DocumentMapper.extractCanvasState(blocks);
      final editorState = EditorState(
        document: DocumentMapper.fromBlockRows(blocks),
      );
      _titleController.text = note.title;
      _loadedNoteId = noteId;
      _canvasState = canvas;
      _inkController.replaceAll(canvas.pageStrokes);

      _txSubscription = editorState.transactionStream.listen((event) {
        if (event.$1 != TransactionTime.after) return;
        _scheduleSaveNote(noteId, editorState);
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

  void _scheduleSaveTitle(String value) {
    final noteId = _loadedNoteId;
    if (noteId == null) return;
    final dao = ref.read(databaseProvider).noteDao;
    _titleSave.schedule(noteId, () => () => dao.updateNoteTitle(noteId, value));
  }

  void _scheduleSaveNote(String noteId, EditorState editorState) {
    final dao = ref.read(databaseProvider).noteDao;
    _blocksSave.schedule(noteId, () {
      final mapped = DocumentMapper.toBlockWriteModels(
        editorState.document,
        canvas: _canvasState,
      );
      return () => dao.saveNoteBlocks(
            noteId: noteId,
            blocks: mapped.blocks,
            previewText: mapped.previewText,
          );
    });
  }

  void _triggerCanvasSave() {
    final noteId = _loadedNoteId;
    final editorState = _editorState;
    if (noteId == null || editorState == null) return;
    _scheduleSaveNote(noteId, editorState);
  }

  void _onPageConfigChanged(NotePageConfig next) {
    setState(() {
      _canvasState = _canvasState.copyWith(pageConfig: next);
    });
    _triggerCanvasSave();
  }

  void _onFloatingImagesChanged(List<FloatingImageItem> next) {
    setState(() {
      _canvasState = _canvasState.copyWith(floatingImages: next);
    });
    _triggerCanvasSave();
  }

  void _onPageStrokesChanged(List<InkStroke> next) {
    _canvasState = _canvasState.copyWith(pageStrokes: next);
    _triggerCanvasSave();
  }

  void _expandPageHeight(double targetHeight) {
    final current = _canvasState.pageConfig.pageHeight;
    if (targetHeight <= current) return;
    _onPageConfigChanged(
      _canvasState.pageConfig.copyWith(
        pageHeight: targetHeight.clamp(kUnifiedPageMinHeight, 24000.0),
      ),
    );
  }

  /// Calcula posição vertical aproximada visível no viewport para soltar novas imagens.
  double _visibleTopY() {
    final ty = _viewportController.value.getTranslation().y;
    final scale = math.max(0.25, _currentScale);
    return ((-ty / scale) + 140).clamp(120.0, _canvasState.pageConfig.pageHeight - 240);
  }

  Future<void> _insertFloatingImage(
    String mediaId,
    String name,
    int? widthPx,
    int? heightPx, {
    String caption = '',
  }) async {
    final aspect = (widthPx != null && heightPx != null && heightPx > 0)
        ? (widthPx / heightPx).clamp(0.35, 3.0)
        : 4 / 3;
    const targetW = 340.0;
    final targetH = (targetW / aspect).clamp(96.0, 480.0);
    final cascade = (_canvasState.floatingImages.length % 5) * 26.0;
    final maxZ = _canvasState.floatingImages
        .fold<int>(0, (m, item) => math.max(m, item.zIndex));

    final item = FloatingImageItem(
      id: _uuid.v7(),
      mediaId: mediaId,
      name: name,
      x: ((kUnifiedPageWidth - targetW) / 2 + cascade)
          .clamp(24.0, kUnifiedPageWidth - targetW - 24),
      y: _visibleTopY() + cascade,
      width: targetW,
      height: targetH,
      zIndex: maxZ + 1,
      caption: caption,
    );

    final nextList = [..._canvasState.floatingImages, item];
    setState(() {
      _canvasState = _canvasState.copyWith(floatingImages: nextList);
      _selectedFloatingImageId = item.id;
      if (_mode == CanvasEditorMode.draw) _mode = CanvasEditorMode.objects;
    });
    if (item.y + item.height + 120 > _canvasState.pageConfig.pageHeight) {
      _expandPageHeight(item.y + item.height + 260);
    } else {
      _triggerCanvasSave();
    }
  }

  /// Converte um bloco legado `study_image` em imagem livre posicionável.
  Future<void> _detachLegacyImageNode(Node node) async {
    final mediaId = node.attributes['mediaId'] as String?;
    if (mediaId == null || mediaId.isEmpty) return;
    final name = node.attributes['name'] as String? ?? 'Imagem';
    final caption = (node.attributes['caption'] as String? ?? '').trim();
    final images = NoteImages(ref.read(databaseProvider));
    final asset = await images.getAsset(mediaId);
    await _insertFloatingImage(
      mediaId,
      name,
      asset?.widthPx,
      asset?.heightPx,
      caption: caption,
    );
    final editor = _editorState;
    if (editor == null || editor.isDisposed) return;
    final tx = editor.transaction;
    if (node.parent?.children.length == 1) {
      tx.insertNode(node.path.next, paragraphNode());
    }
    tx.deleteNode(node);
    await editor.apply(tx);
  }

  void _setMode(CanvasEditorMode next) {
    if (_mode == next) return;
    if (next != CanvasEditorMode.text) {
      FocusScope.of(context).unfocus();
    }
    setState(() {
      _mode = next;
      if (next == CanvasEditorMode.draw) {
        _selectedFloatingImageId = null;
      }
    });
  }

  void _fitViewport(double viewportWidth, {bool forceOneToOne = false}) {
    if (viewportWidth <= 0) return;
    final padding = viewportWidth < 600 ? 12.0 : 32.0;
    final fitScale = ((viewportWidth - padding) / kUnifiedPageWidth)
        .clamp(0.35, 1.0);
    final scale = forceOneToOne ? 1.0 : fitScale;
    final dx = math.max(0.0, (viewportWidth - kUnifiedPageWidth * scale) / 2);
    final matrix = Matrix4.identity()
      ..translateByDouble(dx, 12.0, 0.0, 1.0)
      ..scaleByDouble(scale, scale, 1.0, 1.0);
    _viewportController.value = matrix;
    _currentScale = scale;
  }

  void _zoomBy(double factor, double viewportWidth) {
    final nextScale = (_currentScale * factor).clamp(0.35, 4.0);
    final currentTx = _viewportController.value.getTranslation();
    final dx = nextScale * kUnifiedPageWidth <= viewportWidth
        ? (viewportWidth - kUnifiedPageWidth * nextScale) / 2
        : currentTx.x;
    final matrix = Matrix4.identity()
      ..translateByDouble(dx, currentTx.y, 0.0, 1.0)
      ..scaleByDouble(nextScale, nextScale, 1.0, 1.0);
    _viewportController.value = matrix;
  }

  void _handleDesktopScroll(PointerScrollEvent event, double viewportWidth) {
    final ctrlOrMeta = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (ctrlOrMeta) {
      _zoomBy(event.scrollDelta.dy < 0 ? 1.12 : 0.89, viewportWidth);
      return;
    }
    final m = _viewportController.value.clone();
    final t = m.getTranslation();
    final scale = m.getMaxScaleOnAxis();
    final maxScrollUp = 40.0;
    final minY = -(_canvasState.pageConfig.pageHeight * scale) + 180;
    final nextY = (t.y - event.scrollDelta.dy)
        .clamp(math.min(minY, 0.0), maxScrollUp)
        .toDouble();
    final nextX = t.x - event.scrollDelta.dx;
    m.setTranslationRaw(nextX, nextY, 0);
    _viewportController.value = m;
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

  Future<void> _openPaperSheet() async {
    await showPaperSettingsSheet(
      context,
      current: _canvasState.pageConfig,
      onChanged: _onPageConfigChanged,
      onAddPageSpace: () =>
          _expandPageHeight(_canvasState.pageConfig.pageHeight + 480),
    );
  }

  void _deleteActiveSelection() {
    if (_mode == CanvasEditorMode.draw &&
        _inkController.selectedIds.isNotEmpty) {
      _inkController.deleteSelection();
      return;
    }
    if (_selectedFloatingImageId != null) {
      final id = _selectedFloatingImageId!;
      _selectedFloatingImageId = null;
      _onFloatingImagesChanged(
        _canvasState.floatingImages.where((i) => i.id != id).toList(),
      );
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
    final media = EditorMediaActions(
      context,
      editorState,
      images,
      onInsertFloatingImage: _insertFloatingImage,
    );
    final mediaBuilder = MediaBlockBuilder(
      editorState,
      images,
      onDetachImageToCanvas: _detachLegacyImageNode,
    );
    final pageConfig = _canvasState.pageConfig;
    final isDarkPaper = pageConfig.isDarkBackground(theme.colorScheme.surface);
    final pageTheme = isDarkPaper ? AppTheme.dark() : AppTheme.light();
    final pageHeight = pageConfig.pageHeight;
    final pageBounds = Size(kUnifiedPageWidth, pageHeight);

    final textToolbar = EditorToolbar(
      editorState: editorState,
      mediaMenu: media.menu,
      onInsertDrawing: () => media.insert(Node(type: drawingNodeType)),
    );
    final inkToolbar = InkFloatingToolbar(
      controller: _inkController,
      isCompact: isCompact,
      pageBounds: pageBounds,
      onOpenPaperSettings: _openPaperSheet,
    );
    final objectsToolbar = _ObjectsModeBar(
      mediaMenu: media.menu,
      onOpenPaperSettings: _openPaperSheet,
      onAddSpace: () => _expandPageHeight(pageHeight + 480),
      hasSelection: _selectedFloatingImageId != null,
      onDeleteSelection: _deleteActiveSelection,
    );

    final activeToolbar = switch (_mode) {
      CanvasEditorMode.text => textToolbar,
      CanvasEditorMode.draw => inkToolbar,
      CanvasEditorMode.objects => objectsToolbar,
    };

    final horizontalPad = pageConfig.paper == DrawingPaperStyle.lined &&
            pageConfig.showMarginLine
        ? 82.0
        : 40.0;

    return CallbackShortcuts(
      bindings: {
        if (_mode == CanvasEditorMode.draw) ...{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
              _inkController.undo,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
              _inkController.undo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true):
              _inkController.redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): _inkController.redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: true,
            shift: true,
          ): _inkController.redo,
        },
        if (_mode != CanvasEditorMode.text) ...{
          const SingleActivator(LogicalKeyboardKey.delete):
              _deleteActiveSelection,
          const SingleActivator(LogicalKeyboardKey.backspace):
              _deleteActiveSelection,
        },
      },
      child: Column(
        children: [
          _EditorHeaderBar(
            note: note,
            saveStatus: _saveStatus,
            onRetry: _flushPendingSaves,
            showBackButton: widget.showBackButton,
            isCompact: isCompact,
            focusMode: focusMode,
            mode: _mode,
            onModeChanged: _setMode,
            onOpenPaperSettings: _openPaperSheet,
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
          if (!isCompact) activeToolbar,
          Expanded(
            child: ColoredBox(
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.55),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final vw = constraints.maxWidth;
                  if (!_viewportInitialized ||
                      (_lastViewportWidth - vw).abs() > 80) {
                    _lastViewportWidth = vw;
                    _viewportInitialized = true;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _fitViewport(vw);
                    });
                  }

                  final fitScale = ((vw - (isCompact ? 12 : 32)) /
                          kUnifiedPageWidth)
                      .clamp(0.35, 1.0);

                  final sheet = Container(
                    width: kUnifiedPageWidth,
                    height: pageHeight,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: theme.brightness == Brightness.dark
                                ? 0.42
                                : 0.14,
                          ),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Camada 1: Folha de papel realista + cor de fundo personalizável
                        RepaintBoundary(
                          child: CustomPaint(
                            painter: PaperBackgroundPainter(
                              config: pageConfig,
                              themeSurface: theme.colorScheme.surface,
                            ),
                          ),
                        ),
                        // Camada 2: Título, Tags e Editor de Texto Rico com contraste automático
                        Theme(
                          data: pageTheme,
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: () {
                              if (_selectedFloatingImageId != null) {
                                setState(
                                  () => _selectedFloatingImageId = null,
                                );
                              }
                            },
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    horizontalPad,
                                    20,
                                    32,
                                    4,
                                  ),
                                  child: TextField(
                                    controller: _titleController,
                                    focusNode: _titleFocusNode,
                                    readOnly: _mode != CanvasEditorMode.text,
                                    style: pageTheme.textTheme.headlineSmall
                                        ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: pageConfig.resolveForeground(
                                        theme.colorScheme.surface,
                                      ),
                                    ),
                                    maxLines: 2,
                                    minLines: 1,
                                    decoration: InputDecoration(
                                      hintText: 'Título da nota',
                                      hintStyle: TextStyle(
                                        color:
                                            pageConfig.resolveMutedForeground(
                                          theme.colorScheme.surface,
                                        ),
                                      ),
                                      filled: false,
                                      border: InputBorder.none,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                    onChanged: _scheduleSaveTitle,
                                  ),
                                ),
                                if (note != null)
                                  Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      horizontalPad,
                                      4,
                                      32,
                                      4,
                                    ),
                                    child: Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        ...note.tags.map((tag) {
                                          return InputChip(
                                            visualDensity:
                                                VisualDensity.compact,
                                            avatar: CircleAvatar(
                                              backgroundColor:
                                                  SubjectPalette.parseHex(
                                                tag.colorHex,
                                              ),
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
                                          avatar: const Icon(
                                            LucideIcons.tag,
                                            size: 13,
                                          ),
                                          label: const Text('+ Tag'),
                                          onPressed: () => showTagPickerDialog(
                                            context,
                                            noteId: note.id,
                                            initialSelectedIds: note.tags
                                                .map((t) => t.id)
                                                .toSet(),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                const SizedBox(height: 6),
                                Expanded(
                                  child: IgnorePointer(
                                    ignoring: _mode != CanvasEditorMode.text,
                                    child: AppFlowyEditor(
                                      key: ValueKey(
                                        'editor-${widget.noteId}-$isDarkPaper',
                                      ),
                                      editorState: editorState,
                                      editable: _mode == CanvasEditorMode.text,
                                      editorStyle: _buildEditorStyle(
                                        pageTheme,
                                        pageConfig,
                                        theme.colorScheme.surface,
                                        isCompact,
                                        fontSize,
                                        horizontalPad,
                                      ),
                                      blockComponentBuilders: {
                                        ...standardBlockComponentBuilderMap,
                                        'study_image': mediaBuilder,
                                        'study_video': mediaBuilder,
                                        drawingNodeType:
                                            DrawingBlockBuilder(editorState),
                                        CodeBlockKeys.type:
                                            CodeBlockComponentBuilder(
                                          editorState: editorState,
                                        ),
                                      },
                                      characterShortcutEvents:
                                          studyEditorCharacterShortcuts,
                                      commandShortcutEvents:
                                          studyEditorCommandShortcuts(
                                        media.shortcuts,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        // Camada 3: Imagens livres arrastáveis (estilo Photoshop / GoodNotes)
                        FloatingImageLayer(
                          images: images,
                          items: _canvasState.floatingImages,
                          mode: _mode,
                          pageWidth: kUnifiedPageWidth,
                          pageHeight: pageHeight,
                          selectedId: _selectedFloatingImageId,
                          onSelect: (id) => setState(
                            () => _selectedFloatingImageId = id,
                          ),
                          onChanged: _onFloatingImagesChanged,
                          onRequestHeight: _expandPageHeight,
                        ),
                        // Camada 4: Tinta livre cobrindo 100% da folha (estilo Procreate/Krita)
                        PageInkLayer(
                          controller: _inkController,
                          mode: _mode,
                          pageWidth: kUnifiedPageWidth,
                          pageHeight: pageHeight,
                          isDarkBackground: isDarkPaper,
                          onRequestHeight: _expandPageHeight,
                          onQuickShapeMessage: (msg) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                SnackBar(
                                  duration: const Duration(milliseconds: 1100),
                                  content: Text(msg),
                                ),
                              );
                          },
                        ),
                      ],
                    ),
                  );

                  return media.dropArea(
                    Stack(
                      children: [
                        Listener(
                          onPointerSignal: (signal) {
                            if (signal is PointerScrollEvent) {
                              _handleDesktopScroll(signal, vw);
                            }
                          },
                          child: InteractiveViewer(
                            transformationController: _viewportController,
                            constrained: false,
                            minScale: math.min(0.35, fitScale),
                            maxScale: 4.0,
                            boundaryMargin: const EdgeInsets.all(120),
                            panEnabled: _mode != CanvasEditorMode.draw ||
                                !_inkController.drawWithFinger,
                            scaleEnabled: true,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 80),
                              child: sheet,
                            ),
                          ),
                        ),
                        // Controles discretos de zoom (essenciais no Mobile/Android e Desktop)
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: _ZoomPill(
                            scale: _currentScale,
                            isCompact: isCompact,
                            onZoomOut: () => _zoomBy(0.85, vw),
                            onZoomIn: () => _zoomBy(1.18, vw),
                            onFit: () => _fitViewport(vw),
                            onReset100: () =>
                                _fitViewport(vw, forceOneToOne: true),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          if (isCompact) activeToolbar,
        ],
      ),
    );
  }

  EditorStyle _buildEditorStyle(
    ThemeData pageTheme,
    NotePageConfig pageConfig,
    Color themeSurface,
    bool isCompact,
    double fontSize,
    double leftPad,
  ) {
    final fg = pageConfig.resolveForeground(themeSurface);
    final textConfig = TextStyleConfiguration(
      text: TextStyle(
        fontSize: fontSize,
        height: pageConfig.paper == DrawingPaperStyle.lined
            ? (pageConfig.lineSpacing / fontSize).clamp(1.35, 2.4)
            : 1.55,
        color: fg,
      ),
      bold: const TextStyle(fontWeight: FontWeight.w700),
      italic: const TextStyle(fontStyle: FontStyle.italic),
      underline: const TextStyle(decoration: TextDecoration.underline),
      strikethrough: const TextStyle(decoration: TextDecoration.lineThrough),
      code: TextStyle(
        fontFamily: 'monospace',
        fontSize: fontSize - 1.5,
        color: pageTheme.colorScheme.primary,
        backgroundColor: pageTheme.colorScheme.surfaceContainerHighest,
      ),
      href: TextStyle(
        color: pageTheme.colorScheme.primary,
        decoration: TextDecoration.underline,
      ),
    );
    final padding = EdgeInsets.fromLTRB(leftPad, 8, 32, 80);
    return isCompact
        ? EditorStyle.mobile(
            padding: padding,
            cursorColor: pageTheme.colorScheme.primary,
            selectionColor:
                pageTheme.colorScheme.primary.withValues(alpha: 0.25),
            textStyleConfiguration: textConfig,
          )
        : EditorStyle.desktop(
            padding: padding,
            cursorColor: pageTheme.colorScheme.primary,
            selectionColor:
                pageTheme.colorScheme.primary.withValues(alpha: 0.22),
            textStyleConfiguration: textConfig,
          );
  }
}

class _ObjectsModeBar extends StatelessWidget {
  const _ObjectsModeBar({
    required this.mediaMenu,
    required this.onOpenPaperSettings,
    required this.onAddSpace,
    required this.hasSelection,
    required this.onDeleteSelection,
  });

  final Widget mediaMenu;
  final VoidCallback onOpenPaperSettings;
  final VoidCallback onAddSpace;
  final bool hasSelection;
  final VoidCallback onDeleteSelection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final border = BorderSide(
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
    );
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: border, bottom: border),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          mediaMenu,
          TextButton.icon(
            onPressed: onOpenPaperSettings,
            icon: const Icon(LucideIcons.notebookText, size: 16),
            label: const Text('Papel e fundo'),
          ),
          TextButton.icon(
            onPressed: onAddSpace,
            icon: const Icon(LucideIcons.arrowDownToLine, size: 16),
            label: const Text('+ Espaço'),
          ),
          if (hasSelection)
            TextButton.icon(
              onPressed: onDeleteSelection,
              icon: Icon(
                LucideIcons.trash2,
                size: 16,
                color: theme.colorScheme.error,
              ),
              label: Text(
                'Remover selecionada',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                'Arraste imagens livremente · puxe os cantos para redimensionar',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ZoomPill extends StatelessWidget {
  const _ZoomPill({
    required this.scale,
    required this.isCompact,
    required this.onZoomOut,
    required this.onZoomIn,
    required this.onFit,
    required this.onReset100,
  });

  final double scale;
  final bool isCompact;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomIn;
  final VoidCallback onFit;
  final VoidCallback onReset100;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(20),
      color: theme.colorScheme.surface.withValues(alpha: 0.92),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isCompact)
            IconButton(
              tooltip: 'Diminuir zoom',
              visualDensity: VisualDensity.compact,
              icon: const Icon(LucideIcons.zoomOut, size: 15),
              onPressed: onZoomOut,
            ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 32),
            ),
            onPressed: (scale - 1.0).abs() < 0.05 ? onFit : onReset100,
            child: Text(
              '${(scale * 100).round()}%',
              style: theme.textTheme.labelSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (isCompact)
            IconButton(
              tooltip: 'Ajustar folha à tela',
              visualDensity: VisualDensity.compact,
              icon: const Icon(LucideIcons.maximize2, size: 14),
              onPressed: onFit,
            ),
          if (!isCompact)
            IconButton(
              tooltip: 'Aumentar zoom',
              visualDensity: VisualDensity.compact,
              icon: const Icon(LucideIcons.zoomIn, size: 15),
              onPressed: onZoomIn,
            ),
        ],
      ),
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
    required this.mode,
    required this.onModeChanged,
    required this.onOpenPaperSettings,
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
  final CanvasEditorMode mode;
  final ValueChanged<CanvasEditorMode> onModeChanged;
  final VoidCallback onOpenPaperSettings;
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
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 6),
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
          if (note != null && !isCompact) ...[
            CircleAvatar(radius: 4, backgroundColor: subjectColor),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                note!.subjectName,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 8),
          ],
          // Seletor rápido de modo da folha unificada: Texto / Desenhar / Mover
          _ModeChipBtn(
            tooltip: 'Modo Texto',
            icon: LucideIcons.type,
            label: isCompact ? null : 'Texto',
            selected: mode == CanvasEditorMode.text,
            onTap: () => onModeChanged(CanvasEditorMode.text),
          ),
          _ModeChipBtn(
            tooltip: 'Modo Desenhar sobre a folha',
            icon: LucideIcons.penTool,
            label: isCompact ? null : 'Caneta',
            selected: mode == CanvasEditorMode.draw,
            onTap: () => onModeChanged(CanvasEditorMode.draw),
          ),
          _ModeChipBtn(
            tooltip: 'Modo Mover imagens',
            icon: LucideIcons.move,
            label: isCompact ? null : 'Mover',
            selected: mode == CanvasEditorMode.objects,
            onTap: () => onModeChanged(CanvasEditorMode.objects),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Papel e cor de fundo',
            visualDensity: VisualDensity.compact,
            icon: const Icon(LucideIcons.notebookText, size: 18),
            onPressed: onOpenPaperSettings,
          ),
          if (saveStatus == SaveStatus.error)
            IconButton(
              tooltip: 'Tentar salvar novamente',
              icon: Icon(Icons.refresh, color: color, size: 18),
              onPressed: onRetry,
            )
          else
            Tooltip(
              message: label,
              child: Icon(icon, size: 14, color: color),
            ),
          if (!isCompact) ...[
            const SizedBox(width: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: color),
            ),
          ],
          PopupMenuButton<String>(
            icon: const Icon(LucideIcons.ellipsisVertical, size: 18),
            onSelected: (v) {
              switch (v) {
                case 'paper':
                  onOpenPaperSettings();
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
              const PopupMenuItem(
                value: 'paper',
                child: Text('Papel e cor de fundo'),
              ),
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

class _ModeChipBtn extends StatelessWidget {
  const _ModeChipBtn({
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.label,
  });

  final String tooltip;
  final IconData icon;
  final String? label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: selected ? scheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: label == null ? 8 : 10,
                vertical: 6,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                  if (label != null) ...[
                    const SizedBox(width: 5),
                    Text(
                      label!,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected
                                ? scheme.onPrimaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
