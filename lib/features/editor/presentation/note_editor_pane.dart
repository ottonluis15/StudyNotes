import 'dart:async';
import 'dart:math' as math;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/gestures.dart' show GestureBinding, PointerScrollEvent;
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
import 'canvas/floating_drawing_layer.dart';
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
    this.onBack,
  });

  final String noteId;
  final bool showBackButton;
  final VoidCallback? onBack;

  @override
  ConsumerState<NoteEditorPane> createState() => _NoteEditorPaneState();
}

/// Estado vivo de cada folha aberta na nota (EditorState + PageInkController
/// próprios), evitando descartar nós de `Document` ao alternar entre folhas e
/// permitindo exibir todas as páginas individualmente, embaixo ou lado a lado.
class _LivePageRuntime {
  _LivePageRuntime({
    required this.editorState,
    required this.inkController,
    required this.headerHeight,
  });

  final EditorState editorState;
  final PageInkController inkController;
  StreamSubscription<Object?>? txSubscription;
  double headerHeight;

  void dispose() {
    unawaited(txSubscription?.cancel());
    editorState.dispose();
    inkController.dispose();
  }
}

class _NoteEditorPaneState extends ConsumerState<NoteEditorPane>
    with WidgetsBindingObserver {
  static const Uuid _uuid = Uuid();
  static double _scale2D(Matrix4 m) => math.sqrt(
        m.storage[0] * m.storage[0] + m.storage[1] * m.storage[1],
      );

  static const double _minZoomScale = 0.20;
  static const double _maxZoomScale = 4.0;
  static const double _pageGap = 28.0;
  static const double _deskMarginX = 2400.0;
  static const double _deskMarginTop = 1200.0;
  static const double _deskMarginBottom = 1600.0;

  final List<_LivePageRuntime> _pages = [];
  bool _syncingBrushSettings = false;
  final TextEditingController _titleController = TextEditingController();
  final FocusNode _titleFocusNode = FocusNode();
  final FocusNode _canvasFocusNode = FocusNode(debugLabel: 'unified-canvas');
  final TransformationController _viewportController =
      TransformationController();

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
  int _activePageIndex = 0;
  PageLayoutMode _pageLayoutMode = PageLayoutMode.single;
  CanvasEditorMode _mode = CanvasEditorMode.text;
  String? _selectedFloatingImageId;
  String? _selectedFloatingDrawingId;
  String? _autoOpenDrawingId;

  _LivePageRuntime? get _activeRuntime =>
      _pages.isEmpty ? null : _pages[_activePageIndex.clamp(0, _pages.length - 1)];
  EditorState? get _editorState => _activeRuntime?.editorState;
  PageInkController? get _activeInkController => _activeRuntime?.inkController;

  NotePageConfig get _activePageConfig =>
      _canvasState.pageConfigAt(_activePageIndex);
  List<FloatingImageItem> get _activeFloatingImages =>
      _canvasState.floatingImagesAt(_activePageIndex);
  List<FloatingDrawingItem> get _activeFloatingDrawings =>
      _canvasState.floatingDrawingsAt(_activePageIndex);

  bool _loading = true;
  bool _exporting = false;
  bool _closing = false;
  bool _deactivating = false;
  String? _loadError;
  String? _loadedNoteId;

  double _lastViewportWidth = 0;
  double _lastViewportHeight = 0;
  double _currentScale = 1.0;
  bool _viewportInitialized = false;

  SaveStatus get _saveStatus {
    final statuses = [_blocksSave.status, _titleSave.status];
    if (statuses.contains(SaveStatus.error)) return SaveStatus.error;
    if (statuses.contains(SaveStatus.saving)) return SaveStatus.saving;
    return SaveStatus.saved;
  }

  void _refreshSaveStatus() {
    if (!_closing && !_deactivating && mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _writes = ref.read(noteWritesProvider);
    _saveCallbacks = ref.read(editorSaveCallbacksProvider);
    _saveCallbacks.add(_flushForBackup);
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

  void _disposePagesNow(List<_LivePageRuntime> toDispose) {
    for (final p in toDispose) {
      p.dispose();
    }
  }

  void _disposePagesAfterFrame(List<_LivePageRuntime> toDispose) {
    if (toDispose.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disposePagesNow(toDispose);
    });
  }

  @override
  void activate() {
    _deactivating = false;
    super.activate();
  }

  @override
  void deactivate() {
    // Dispara o flush antes que um novo NoteEditorPane (ao redimensionar entre
    // CompactWorkspace e AdaptiveWorkspaceShell) execute initState -> _loadNote.
    _deactivating = true;
    unawaited(_flushPendingSaves());
    super.deactivate();
  }

  @override
  void dispose() {
    _saveCallbacks.remove(_flushForBackup);
    WidgetsBinding.instance.removeObserver(this);
    _closing = true;
    unawaited(_flushPendingSaves());
    _blocksSave.dispose();
    _titleSave.dispose();
    _disposePagesNow(List<_LivePageRuntime>.of(_pages));
    _pages.clear();
    _titleController.dispose();
    _titleFocusNode.dispose();
    _canvasFocusNode.dispose();
    _viewportController.removeListener(_onViewportChanged);
    _viewportController.dispose();
    super.dispose();
  }

  _LivePageRuntime _createPageRuntime({
    required String noteId,
    required Document document,
    required List<InkStroke> strokes,
    required bool isFirstPage,
    PageInkController? inheritBrushFrom,
  }) {
    final editorState = EditorState(document: document);
    final inkController = PageInkController(initialStrokes: strokes);
    if (inheritBrushFrom != null) {
      inkController.copyBrushSettingsFrom(inheritBrushFrom);
    }
    final runtime = _LivePageRuntime(
      editorState: editorState,
      inkController: inkController,
      headerHeight: isFirstPage ? 96.0 : 46.0,
    );
    inkController.onStrokesCommitted = (next) {
      final idx = _pages.indexOf(runtime);
      if (idx >= 0) _onPageStrokesChanged(idx, next);
    };
    inkController.addListener(() {
      if (_syncingBrushSettings) return;
      _syncingBrushSettings = true;
      try {
        for (final other in _pages) {
          if (!identical(other.inkController, inkController)) {
            other.inkController.copyBrushSettingsFrom(inkController);
          }
        }
      } finally {
        _syncingBrushSettings = false;
      }
    });
    runtime.txSubscription = editorState.transactionStream.listen((event) {
      if (event.$1 != TransactionTime.after) return;
      final idx = _pages.indexOf(runtime);
      if (idx >= 0) {
        _ensurePageFitsDocument(idx, editorState);
      }
      _scheduleSaveNote(noteId);
    });
    return runtime;
  }

  void _onViewportChanged() {
    final nextScale = _scale2D(_viewportController.value);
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
    final oldPages = List<_LivePageRuntime>.of(_pages);
    setState(() {
      _loading = true;
      _loadError = null;
      _selectedFloatingImageId = null;
      _selectedFloatingDrawingId = null;
      _autoOpenDrawingId = null;
      _viewportInitialized = false;
      _pages.clear();
    });
    _disposePagesAfterFrame(oldPages);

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
      final page0Doc = DocumentMapper.fromBlockRows(blocks);
      final runtimes = <_LivePageRuntime>[
        _createPageRuntime(
          noteId: noteId,
          document: page0Doc,
          strokes: canvas.pageStrokes,
          isFirstPage: true,
        ),
        for (final extra in canvas.extraPages)
          _createPageRuntime(
            noteId: noteId,
            document: DocumentMapper.documentFromSheetJson(extra.documentJson),
            strokes: extra.pageStrokes,
            isFirstPage: false,
          ),
      ];

      _titleController.text = note.title;
      _loadedNoteId = noteId;
      _canvasState = canvas;
      _activePageIndex = 0;

      setState(() {
        _pages
          ..clear()
          ..addAll(runtimes);
        _loading = false;
        _titleSave.status = SaveStatus.saved;
        _blocksSave.status = SaveStatus.saved;
      });
      for (var i = 0; i < _pages.length; i++) {
        _ensurePageFitsDocument(i, _pages[i].editorState);
      }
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

  void _captureAllExtraDocuments() {
    if (_pages.length <= 1 || _canvasState.extraPages.isEmpty) return;
    final updatedExtra = <NotePageSheet>[];
    for (var i = 0; i < _canvasState.extraPages.length; i++) {
      final sheet = _canvasState.extraPages[i];
      if (i + 1 < _pages.length) {
        updatedExtra.add(
          sheet.copyWith(
            documentJson: _pages[i + 1].editorState.document.toJson(),
          ),
        );
      } else {
        updatedExtra.add(sheet);
      }
    }
    _canvasState =
        _canvasState.copyWith(extraPages: List.unmodifiable(updatedExtra));
  }

  void _scheduleSaveNote(String noteId) {
    final dao = ref.read(databaseProvider).noteDao;
    _blocksSave.schedule(noteId, () {
      _captureAllExtraDocuments();
      final page0Doc = _pages.isNotEmpty
          ? _pages.first.editorState.document
          : Document.blank(withInitialText: true);
      final mapped = DocumentMapper.toBlockWriteModels(
        page0Doc,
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
    if (noteId == null || _pages.isEmpty) return;
    _scheduleSaveNote(noteId);
  }

  void _onPageConfigChanged(NotePageConfig next, {int? pageIndex}) {
    final idx = pageIndex ?? _activePageIndex;
    final prevOrientation = _canvasState.pageConfigAt(idx).orientation;
    setState(() {
      if (idx == 0) {
        _canvasState = _canvasState.copyWith(pageConfig: next);
      } else if (idx - 1 < _canvasState.extraPages.length) {
        final extra = List<NotePageSheet>.of(_canvasState.extraPages);
        extra[idx - 1] = extra[idx - 1].copyWith(pageConfig: next);
        _canvasState =
            _canvasState.copyWith(extraPages: List.unmodifiable(extra));
      }
    });
    _triggerCanvasSave();
    if (next.orientation != prevOrientation && _lastViewportWidth > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _fitViewport(_lastViewportWidth, viewportHeight: _lastViewportHeight);
      });
    }
  }

  void _onFloatingImagesChanged(
    List<FloatingImageItem> next, {
    int? pageIndex,
  }) {
    final idx = pageIndex ?? _activePageIndex;
    setState(() {
      if (idx == 0) {
        _canvasState = _canvasState.copyWith(floatingImages: next);
      } else if (idx - 1 < _canvasState.extraPages.length) {
        final extra = List<NotePageSheet>.of(_canvasState.extraPages);
        extra[idx - 1] = extra[idx - 1].copyWith(
          floatingImages: List.unmodifiable(next),
        );
        _canvasState =
            _canvasState.copyWith(extraPages: List.unmodifiable(extra));
      }
    });
    _triggerCanvasSave();
  }

  void _onFloatingDrawingsChanged(
    List<FloatingDrawingItem> next, {
    int? pageIndex,
  }) {
    final idx = pageIndex ?? _activePageIndex;
    setState(() {
      if (idx == 0) {
        _canvasState = _canvasState.copyWith(floatingDrawings: next);
      } else if (idx - 1 < _canvasState.extraPages.length) {
        final extra = List<NotePageSheet>.of(_canvasState.extraPages);
        extra[idx - 1] = extra[idx - 1].copyWith(
          floatingDrawings: List.unmodifiable(next),
        );
        _canvasState =
            _canvasState.copyWith(extraPages: List.unmodifiable(extra));
      }
    });
    _triggerCanvasSave();
  }

  void _onPageStrokesChanged(int idx, List<InkStroke> next) {
    if (idx == 0) {
      _canvasState = _canvasState.copyWith(pageStrokes: next);
    } else if (idx - 1 < _canvasState.extraPages.length) {
      final extra = List<NotePageSheet>.of(_canvasState.extraPages);
      extra[idx - 1] = extra[idx - 1].copyWith(
        pageStrokes: List.unmodifiable(next),
      );
      _canvasState =
          _canvasState.copyWith(extraPages: List.unmodifiable(extra));
    }
    _triggerCanvasSave();
  }

  void _activatePageIfNeeded(int pageIndex) {
    if (pageIndex == _activePageIndex ||
        pageIndex < 0 ||
        pageIndex >= _pages.length) {
      return;
    }
    setState(() {
      _activePageIndex = pageIndex;
      _selectedFloatingImageId = null;
      _selectedFloatingDrawingId = null;
    });
  }

  void _selectPage(int targetIndex) {
    if (_pages.isEmpty) return;
    final clamped = targetIndex.clamp(0, _pages.length - 1);
    if (clamped == _activePageIndex) return;
    setState(() {
      _activePageIndex = clamped;
      _selectedFloatingImageId = null;
      _selectedFloatingDrawingId = null;
    });
    if (_pageLayoutMode == PageLayoutMode.single) {
      _centerViewport(_lastViewportWidth, _lastViewportHeight, resetTop: true);
    } else {
      _focusPageInMultiLayout(clamped);
    }
  }

  void _focusPageInMultiLayout(int index, {double? targetScale}) {
    if (_lastViewportWidth <= 0 || index < 0 || index >= _pages.length) return;
    final scale = (targetScale ?? _currentScale)
        .clamp(_minZoomScale, _maxZoomScale)
        .toDouble();
    final contentSize = _layoutContentSize();
    final scaledW = contentSize.width * scale;
    final double dx;
    final double dy;
    if (_pageLayoutMode == PageLayoutMode.sideBySide) {
      var pageLeft = 0.0;
      for (var i = 0; i < index; i++) {
        pageLeft += _canvasState.pageConfigAt(i).pageWidth + _pageGap;
      }
      final activeW = _canvasState.pageConfigAt(index).pageWidth;
      if (scaledW <= _lastViewportWidth) {
        dx = (_lastViewportWidth - scaledW) / 2.0 - _deskMarginX * scale;
      } else {
        dx = (_lastViewportWidth - activeW * scale) / 2.0 -
            (_deskMarginX + pageLeft) * scale;
      }
      dy = 12.0 - _deskMarginTop * scale;
    } else {
      var pageTop = 0.0;
      for (var i = 0; i < index; i++) {
        pageTop += _canvasState.pageConfigAt(i).pageHeight + _pageGap;
      }
      dx = (_lastViewportWidth - scaledW) / 2.0 - _deskMarginX * scale;
      dy = 12.0 - (_deskMarginTop + pageTop) * scale;
    }
    final matrix = Matrix4.identity()
      ..translateByDouble(dx, dy, 0.0, 1.0)
      ..scaleByDouble(scale, scale, scale, 1.0);
    _viewportController.value = matrix;
    if ((_currentScale - scale).abs() > 0.001 && mounted) {
      setState(() => _currentScale = scale);
    } else {
      _currentScale = scale;
    }
  }

  void _setPageLayoutMode(PageLayoutMode next) {
    if (_pageLayoutMode == next) return;
    setState(() => _pageLayoutMode = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _fitViewport(_lastViewportWidth, viewportHeight: _lastViewportHeight);
    });
  }

  void _addNewPage() {
    final noteId = _loadedNoteId;
    if (noteId == null || _pages.isEmpty) return;
    _captureAllExtraDocuments();
    final inherited = _activePageConfig.copyWith(
      pageHeight: _activePageConfig.minPageHeight,
    );
    final freshDoc = Document.blank(withInitialText: true);
    final newSheet = NotePageSheet(
      id: _uuid.v7(),
      inkBlockId: _uuid.v7(),
      pageConfig: inherited,
      documentJson: freshDoc.toJson(),
    );
    final runtime = _createPageRuntime(
      noteId: noteId,
      document: freshDoc,
      strokes: const [],
      isFirstPage: false,
      inheritBrushFrom: _activeInkController,
    );
    final nextExtra = [..._canvasState.extraPages, newSheet];
    final nextIdx = _pages.length;
    setState(() {
      _canvasState =
          _canvasState.copyWith(extraPages: List.unmodifiable(nextExtra));
      _pages.add(runtime);
      _activePageIndex = nextIdx;
      _selectedFloatingImageId = null;
      _selectedFloatingDrawingId = null;
    });
    _triggerCanvasSave();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pageLayoutMode == PageLayoutMode.single) {
        _centerViewport(_lastViewportWidth, _lastViewportHeight, resetTop: true);
      } else {
        final safeScale = _ensureReadableMultiScale();
        _focusPageInMultiLayout(nextIdx, targetScale: safeScale);
      }
    });
  }

  double _ensureReadableMultiScale() {
    if (_lastViewportWidth <= 0) return _currentScale;
    final padding = _lastViewportWidth < 600 ? 12.0 : 32.0;
    final singleFit = ((_lastViewportWidth - padding) / _activePageConfig.pageWidth)
        .clamp(_minZoomScale, 1.0);
    // Evita manter um zoom encolhido (< 75% do tamanho de 1 folha legível)
    // ao criar folhas nos modos vertical ou lado a lado.
    return _currentScale < singleFit * 0.75 ? singleFit : _currentScale;
  }

  void _duplicateCurrentPage() {
    final noteId = _loadedNoteId;
    final active = _activeRuntime;
    if (noteId == null || active == null) return;
    _captureAllExtraDocuments();
    final clonedDoc = Document.fromJson(active.editorState.document.toJson());
    final clonedImages = [
      for (final img in _activeFloatingImages) img.copyWith(id: _uuid.v7()),
    ];
    final clonedDrawings = [
      for (final drw in _activeFloatingDrawings)
        drw.copyWith(
          id: _uuid.v7(),
          strokes: [
            for (final s in drw.strokes)
              InkStroke(
                InkStroke.uuid.v4(),
                s.tool,
                s.argb,
                s.width,
                s.points,
                opacity: s.opacity,
              ),
          ],
        ),
    ];
    final clonedStrokes = [
      for (final s in _canvasState.pageStrokesAt(_activePageIndex))
        InkStroke(
          InkStroke.uuid.v4(),
          s.tool,
          s.argb,
          s.width,
          s.points,
          opacity: s.opacity,
        ),
    ];
    final copySheet = NotePageSheet(
      id: _uuid.v7(),
      inkBlockId: _uuid.v7(),
      pageConfig: _activePageConfig,
      floatingImages: List.unmodifiable(clonedImages),
      floatingDrawings: List.unmodifiable(clonedDrawings),
      pageStrokes: List.unmodifiable(clonedStrokes),
      documentJson: clonedDoc.toJson(),
    );
    final runtime = _createPageRuntime(
      noteId: noteId,
      document: clonedDoc,
      strokes: clonedStrokes,
      isFirstPage: false,
      inheritBrushFrom: _activeInkController,
    );
    final insertExtraAt = _activePageIndex;
    final nextExtra = List<NotePageSheet>.of(_canvasState.extraPages)
      ..insert(insertExtraAt, copySheet);
    final targetIdx = _activePageIndex + 1;
    setState(() {
      _canvasState =
          _canvasState.copyWith(extraPages: List.unmodifiable(nextExtra));
      _pages.insert(targetIdx, runtime);
      _activePageIndex = targetIdx;
      _selectedFloatingImageId = null;
      _selectedFloatingDrawingId = null;
    });
    _triggerCanvasSave();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pageLayoutMode == PageLayoutMode.single) {
        _centerViewport(_lastViewportWidth, _lastViewportHeight, resetTop: true);
      } else {
        final safeScale = _ensureReadableMultiScale();
        _focusPageInMultiLayout(targetIdx, targetScale: safeScale);
      }
    });
  }

  Future<void> _deleteCurrentPage() async {
    if (_canvasState.totalPages <= 1 || _pages.length <= 1) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Excluir Folha ${_activePageIndex + 1}?'),
        content: const Text(
          'O texto, imagens e desenhos desta folha serão removidos da nota.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir folha'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    _captureAllExtraDocuments();
    final removed = _pages[_activePageIndex];
    setState(() {
      if (_activePageIndex == 0) {
        final promoted = _canvasState.extraPages.first;
        _pages.removeAt(0);
        _pages.first.headerHeight = 96.0;
        _canvasState = _canvasState.copyWith(
          pageConfig: promoted.pageConfig,
          floatingImages: promoted.floatingImages,
          floatingDrawings: promoted.floatingDrawings,
          pageStrokes: promoted.pageStrokes,
          extraPages: List.unmodifiable(_canvasState.extraPages.sublist(1)),
        );
        _activePageIndex = 0;
      } else {
        final nextExtra = List<NotePageSheet>.of(_canvasState.extraPages)
          ..removeAt(_activePageIndex - 1);
        _pages.removeAt(_activePageIndex);
        _canvasState =
            _canvasState.copyWith(extraPages: List.unmodifiable(nextExtra));
        _activePageIndex = math.max(0, _activePageIndex - 1);
      }
      _selectedFloatingImageId = null;
      _selectedFloatingDrawingId = null;
    });
    _disposePagesAfterFrame([removed]);
    _triggerCanvasSave();
  }

  void _expandPageHeight(double targetHeight, {int? pageIndex}) {
    final idx = pageIndex ?? _activePageIndex;
    final cfg = _canvasState.pageConfigAt(idx);
    if (targetHeight <= cfg.pageHeight) return;
    _onPageConfigChanged(
      cfg.copyWith(
        pageHeight: targetHeight.clamp(cfg.minPageHeight, 24000.0),
      ),
      pageIndex: idx,
    );
  }

  /// Expande a altura da folha automaticamente quando o texto cresce, mantendo
  /// linhas pautadas, imagens livres e traços sempre sincronizados sem rolagem
  /// interna separada dentro do AppFlowyEditor.
  void _ensurePageFitsDocument(int pageIndex, EditorState editorState) {
    if (pageIndex < 0 || pageIndex >= _pages.length) return;
    final cfg = _canvasState.pageConfigAt(pageIndex);
    final step = cfg.lineSpacing.clamp(20.0, 56.0);
    var estimatedLines = 0;
    for (final node in editorState.document.root.children) {
      final text = node.delta?.toPlainText() ?? '';
      if (node.type == HeadingBlockKeys.type) {
        estimatedLines += 2;
      } else if (node.type == CodeBlockKeys.type ||
          node.type == 'study_image' ||
          node.type == 'study_video' ||
          node.type == drawingNodeType) {
        estimatedLines += 9;
      } else {
        estimatedLines += math.max(1, (text.length / 66).ceil());
      }
    }
    final needed = _pages[pageIndex].headerHeight + estimatedLines * step + 280.0;
    if (needed > cfg.pageHeight) {
      _expandPageHeight(needed + 320.0, pageIndex: pageIndex);
    }
  }

  /// Calcula posição vertical aproximada visível no viewport para soltar novas imagens.
  double _visibleTopY() {
    final ty = _viewportController.value.getTranslation().y;
    final scale = math.max(_minZoomScale, _currentScale);
    return ((-ty / scale) - _deskMarginTop + 140)
        .clamp(120.0, _activePageConfig.pageHeight - 240);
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
    final currentImages = _activeFloatingImages;
    final cascade = (currentImages.length % 5) * 26.0;
    final maxZ =
        currentImages.fold<int>(0, (m, item) => math.max(m, item.zIndex));

    final pageW = _activePageConfig.pageWidth;
    final item = FloatingImageItem(
      id: _uuid.v7(),
      mediaId: mediaId,
      name: name,
      x: ((pageW - targetW) / 2 + cascade).clamp(24.0, pageW - targetW - 24),
      y: _visibleTopY() + cascade,
      width: targetW,
      height: targetH,
      zIndex: maxZ + 1,
      caption: caption,
    );

    final nextList = [...currentImages, item];
    _onFloatingImagesChanged(nextList);
    setState(() {
      _selectedFloatingImageId = item.id;
      if (_mode == CanvasEditorMode.draw) _mode = CanvasEditorMode.objects;
    });
    if (item.y + item.height + 120 > _activePageConfig.pageHeight) {
      _expandPageHeight(item.y + item.height + 260);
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

  void _insertFloatingDrawing({
    bool openImmediately = false,
    DrawingPaperStyle paper = DrawingPaperStyle.blank,
    int backgroundColorArgb = 0xFFFFFFFF,
    List<InkStroke> strokes = const [],
    List<DrawingTextBox> textBoxes = const [],
  }) {
    final currentDrawings = _activeFloatingDrawings;
    final cascade = (currentDrawings.length % 5) * 24.0;
    final maxZ =
        currentDrawings.fold<int>(0, (m, item) => math.max(m, item.zIndex));
    final pageW = _activePageConfig.pageWidth;
    final targetW = math.min(420.0, pageW - 48.0);
    const targetH = 280.0;
    final item = FloatingDrawingItem(
      id: _uuid.v7(),
      x: ((pageW - targetW) / 2 + cascade).clamp(24.0, pageW - targetW - 24),
      y: _visibleTopY() + cascade,
      width: targetW,
      height: targetH,
      zIndex: maxZ + 1,
      paper: paper,
      backgroundColorArgb: backgroundColorArgb,
      strokes: List.unmodifiable(strokes),
      textBoxes: List.unmodifiable(textBoxes),
    );
    _onFloatingDrawingsChanged([...currentDrawings, item]);
    setState(() {
      _selectedFloatingImageId = null;
      _selectedFloatingDrawingId = item.id;
      if (openImmediately) _autoOpenDrawingId = item.id;
      if (_mode == CanvasEditorMode.draw) _mode = CanvasEditorMode.objects;
    });
    if (item.y + item.height + 140 > _activePageConfig.pageHeight) {
      _expandPageHeight(item.y + item.height + 260);
    }
  }

  /// Converte um bloco legado `drawing` inline em uma caixa de desenho livre.
  Future<void> _detachLegacyDrawingNode(Node node) async {
    final rawInk = node.attributes['ink'] as List? ?? const [];
    final strokes = <InkStroke>[];
    for (final raw in rawInk) {
      if (raw is Map) {
        try {
          strokes.add(InkStroke.read(raw));
        } catch (_) {}
      }
    }
    final paper = DrawingPaperStyle.fromKey(node.attributes['paper']);
    final bgColor =
        (node.attributes['bgColor'] as num?)?.toInt() ?? 0xFFFFFFFF;
    final textBoxes = DrawingTextBox.listFromJson(node.attributes['textBoxes']);
    _insertFloatingDrawing(
      paper: paper,
      backgroundColorArgb: bgColor,
      strokes: strokes,
      textBoxes: textBoxes,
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

  /// Abre busca/salto rápido de folha por número (ex.: `3`) ou texto contido.
  Future<void> _openPageSearchSheet() async {
    if (_pages.isEmpty) return;
    final entries = <_PageSearchEntry>[
      for (var i = 0; i < _pages.length; i++)
        () {
          final docText = DocumentMapper.extractPlainTextFromDocumentJson(
            _pages[i].editorState.document.toJson(),
          );
          final captions = _canvasState
              .floatingImagesAt(i)
              .map((img) => img.caption.isEmpty ? img.name : '${img.name} ${img.caption}')
              .join(' ');
          final drawingTexts = _canvasState
              .floatingDrawingsAt(i)
              .expand((drw) => drw.textBoxes)
              .map((box) => box.text.trim())
              .where((s) => s.isNotEmpty)
              .join(' ');
          final combined = [docText, captions, drawingTexts]
              .where((s) => s.trim().isNotEmpty)
              .join('\n');
          return _PageSearchEntry(
            index: i,
            orientation: _canvasState.pageConfigAt(i).orientation,
            plainText: combined,
            imageCount: _canvasState.floatingImagesAt(i).length,
            drawingCount: _canvasState.floatingDrawingsAt(i).length +
                (_canvasState.pageStrokesAt(i).isNotEmpty ? 1 : 0),
          );
        }(),
    ];

    final isCompact = Breakpoints.isCompact(context);
    int? chosen;
    if (isCompact) {
      chosen = await showModalBottomSheet<int>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.68,
            child: _PageSearchBody(
              entries: entries,
              currentIndex: _activePageIndex,
            ),
          ),
        ),
      );
    } else {
      chosen = await showDialog<int>(
        context: context,
        builder: (ctx) => Dialog(
          child: SizedBox(
            width: 440,
            height: 460,
            child: _PageSearchBody(
              entries: entries,
              currentIndex: _activePageIndex,
            ),
          ),
        ),
      );
    }
    if (chosen != null && mounted) {
      _selectPage(chosen);
    }
  }

  void _setMode(CanvasEditorMode next) {
    if (_mode == next) return;
    if (next != CanvasEditorMode.text) {
      // Transfere foco para o contêiner da folha (fecha teclado virtual no
      // mobile e mantém atalhos de teclado imediatos no desktop).
      _canvasFocusNode.requestFocus();
    }
    setState(() {
      _mode = next;
      if (next == CanvasEditorMode.draw) {
        _selectedFloatingImageId = null;
      }
    });
  }

  /// Tamanho lógico total ocupado pelas folhas no modo de exibição atual.
  Size _layoutContentSize() {
    final count = math.max(1, _canvasState.totalPages);
    if (_pageLayoutMode == PageLayoutMode.single || count == 1) {
      return Size(_activePageConfig.pageWidth, _activePageConfig.pageHeight);
    }
    if (_pageLayoutMode == PageLayoutMode.sideBySide) {
      var totalW = 0.0;
      var maxH = kUnifiedLandscapeMinHeight;
      for (var i = 0; i < count; i++) {
        final cfg = _canvasState.pageConfigAt(i);
        totalW += cfg.pageWidth;
        if (i > 0) totalW += _pageGap;
        maxH = math.max(maxH, cfg.pageHeight);
      }
      return Size(totalW, maxH);
    }
    var maxW = kUnifiedPageWidth;
    var totalH = 0.0;
    for (var i = 0; i < count; i++) {
      final cfg = _canvasState.pageConfigAt(i);
      maxW = math.max(maxW, cfg.pageWidth);
      totalH += cfg.pageHeight;
      if (i > 0) totalH += _pageGap;
    }
    return Size(maxW, totalH);
  }

  void _fitViewport(
    double viewportWidth, {
    double? viewportHeight,
    bool forceOneToOne = false,
  }) {
    if (viewportWidth <= 0) return;
    final vh = viewportHeight ?? _lastViewportHeight;
    final padding = viewportWidth < 600 ? 12.0 : 32.0;
    final count = math.max(1, _canvasState.totalPages);
    // Calcula o zoom sempre com base em 1 folha legível (ou até 2 no desktop
    // em Lado a lado), evitando encolher tudo quando a nota tem muitas folhas.
    final double fitTargetWidth;
    if (_pageLayoutMode == PageLayoutMode.sideBySide && count > 1) {
      if (viewportWidth < 760) {
        fitTargetWidth = _activePageConfig.pageWidth;
      } else {
        final firstW = _canvasState.pageConfigAt(_activePageIndex).pageWidth;
        final otherIdx = _activePageIndex + 1 < count
            ? _activePageIndex + 1
            : _activePageIndex - 1;
        final otherW = _canvasState.pageConfigAt(otherIdx).pageWidth;
        fitTargetWidth = firstW + _pageGap + otherW;
      }
    } else {
      fitTargetWidth = _activePageConfig.pageWidth;
    }
    final fitScale = ((viewportWidth - padding) / fitTargetWidth)
        .clamp(_minZoomScale, 1.0);
    final scale = forceOneToOne ? 1.0 : fitScale;
    if (_pageLayoutMode == PageLayoutMode.single || count == 1) {
      _centerViewport(viewportWidth, vh, targetScale: scale, resetTop: true);
    } else {
      _focusPageInMultiLayout(_activePageIndex, targetScale: scale);
    }
  }

  /// Centraliza as folhas na janela mantendo o zoom atual (ou aplicando
  /// [targetScale] quando informado).
  void _centerViewport(
    double viewportWidth,
    double viewportHeight, {
    double? targetScale,
    bool resetTop = false,
  }) {
    if (viewportWidth <= 0) return;
    final scale = (targetScale ?? _currentScale)
        .clamp(_minZoomScale, _maxZoomScale)
        .toDouble();
    final contentSize = _layoutContentSize();
    final scaledW = contentSize.width * scale;
    final scaledH = contentSize.height * scale;
    final dx = (viewportWidth - scaledW) / 2.0 - _deskMarginX * scale;
    final currentTy = _viewportController.value.getTranslation().y;
    final double dy;
    if (viewportHeight > 0 && scaledH <= viewportHeight - 24.0) {
      dy = (viewportHeight - scaledH) / 2.0 - _deskMarginTop * scale;
    } else if (resetTop) {
      dy = 12.0 - _deskMarginTop * scale;
    } else {
      final maxTy = 12.0 - _deskMarginTop * scale;
      final minTy = viewportHeight > 0
          ? math.min(
              maxTy,
              viewportHeight - scaledH - 24.0 - _deskMarginTop * scale,
            )
          : -scaledH + 180.0 - _deskMarginTop * scale;
      dy = (currentTy > maxTy + 20.0 || currentTy < minTy)
          ? maxTy
          : currentTy.clamp(minTy, maxTy).toDouble();
    }
    final matrix = Matrix4.identity()
      ..translateByDouble(dx, dy, 0.0, 1.0)
      ..scaleByDouble(scale, scale, scale, 1.0);
    _viewportController.value = matrix;
    if ((_currentScale - scale).abs() > 0.001 && mounted) {
      setState(() => _currentScale = scale);
    } else {
      _currentScale = scale;
    }
  }

  void _zoomBy(double factor, double viewportWidth, [double? viewportHeight]) {
    if (viewportWidth <= 0) return;
    final vh = viewportHeight ?? _lastViewportHeight;
    final oldScale = _scale2D(_viewportController.value);
    final nextScale = (oldScale * factor)
        .clamp(_minZoomScale, _maxZoomScale)
        .toDouble();
    final currentTx = _viewportController.value.getTranslation();

    final centerX = viewportWidth / 2.0;
    final sceneX = (centerX - currentTx.x) / oldScale;
    final nextX = centerX - sceneX * nextScale;

    final double nextY;
    if (vh > 0) {
      final centerY = vh / 2.0;
      final sceneY = (centerY - currentTx.y) / oldScale;
      nextY = centerY - sceneY * nextScale;
    } else {
      nextY = currentTx.y;
    }

    final matrix = Matrix4.identity()
      ..translateByDouble(nextX, nextY, 0.0, 1.0)
      ..scaleByDouble(nextScale, nextScale, nextScale, 1.0);
    _viewportController.value = matrix;
    if (mounted) {
      setState(() => _currentScale = nextScale);
    }
  }

  void _handleDesktopScroll(
    PointerScrollEvent event,
    double viewportWidth,
    double viewportHeight,
  ) {
    final ctrlOrMeta = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (ctrlOrMeta) {
      _zoomBy(
        event.scrollDelta.dy < 0 ? 1.12 : 0.88,
        viewportWidth,
        viewportHeight,
      );
      return;
    }
    final m = _viewportController.value.clone();
    final t = m.getTranslation();
    final scale = _scale2D(m);
    final contentSize = _layoutContentSize();
    final totalDeskW = (contentSize.width + _deskMarginX * 2) * scale;
    final totalDeskH =
        (contentSize.height + _deskMarginTop + _deskMarginBottom) * scale;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final dxDelta = shift ? event.scrollDelta.dy : event.scrollDelta.dx;
    final dyDelta = shift ? 0.0 : event.scrollDelta.dy;

    final minY = viewportHeight > 0
        ? math.min(40.0, viewportHeight - totalDeskH)
        : -totalDeskH + 180.0;
    final nextY = (t.y - dyDelta).clamp(minY, 40.0).toDouble();
    final minX = math.min(60.0, viewportWidth - totalDeskW);
    final nextX = (t.x - dxDelta).clamp(minX, 60.0).toDouble();
    m.setTranslationRaw(nextX, nextY, 0);
    _viewportController.value = m;
  }

  void _nudgeSelectedImage(double dx, double dy) {
    final id = _selectedFloatingImageId;
    if (id == null) return;
    final current = _activeFloatingImages;
    final idx = current.indexWhere((i) => i.id == id);
    if (idx < 0) return;
    final item = current[idx];
    if (item.locked) return;
    final updated = item.copyWith(
      x: (item.x + dx)
          .clamp(0.0, _activePageConfig.pageWidth - 48.0)
          .toDouble(),
      y: (item.y + dy).clamp(0.0, 23000.0).toDouble(),
    );
    final next = List<FloatingImageItem>.of(current);
    next[idx] = updated;
    _onFloatingImagesChanged(next);
  }

  void _rotateSelectedImageBy(double deltaRadians) {
    final id = _selectedFloatingImageId;
    if (id == null) return;
    final current = _activeFloatingImages;
    final idx = current.indexWhere((i) => i.id == id);
    if (idx < 0) return;
    final item = current[idx];
    if (item.locked) return;
    final updated = item.copyWith(rotation: item.rotation + deltaRadians);
    final next = List<FloatingImageItem>.of(current);
    next[idx] = updated;
    _onFloatingImagesChanged(next);
  }

  void _handleEscape() {
    if (_mode == CanvasEditorMode.draw) {
      final ink = _activeInkController;
      if (ink != null && ink.selectedIds.isNotEmpty) {
        ink.setSelectedIds(const {});
      } else {
        _setMode(CanvasEditorMode.text);
      }
      return;
    }
    if (_mode == CanvasEditorMode.objects) {
      if (_selectedFloatingImageId != null ||
          _selectedFloatingDrawingId != null) {
        setState(() {
          _selectedFloatingImageId = null;
          _selectedFloatingDrawingId = null;
        });
      } else {
        _setMode(CanvasEditorMode.text);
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
      current: _activePageConfig,
      onChanged: _onPageConfigChanged,
      onAddPageSpace: () =>
          _expandPageHeight(_activePageConfig.pageHeight + 480),
    );
  }

  void _focusLastTextLine(int pageIndex) {
    if (_mode != CanvasEditorMode.text) return;
    if (pageIndex < 0 || pageIndex >= _pages.length) return;
    _activatePageIfNeeded(pageIndex);
    if (_selectedFloatingImageId != null ||
        _selectedFloatingDrawingId != null) {
      setState(() {
        _selectedFloatingImageId = null;
        _selectedFloatingDrawingId = null;
      });
    }
    _titleFocusNode.unfocus();
    final editorState = _pages[pageIndex].editorState;
    if (!editorState.editable || editorState.isDisposed) return;

    final last = editorState.document.root.children.lastOrNull;
    final Selection target;
    if (last != null && last.delta != null) {
      target = Selection.collapsed(
        Position(path: last.path, offset: last.delta!.length),
      );
    } else {
      final newPath = [editorState.document.root.children.length];
      target = Selection.collapsed(Position(path: newPath, offset: 0));
      final tx = editorState.transaction
        ..insertNode(newPath, paragraphNode())
        ..afterSelection = target;
      unawaited(editorState.apply(tx, withUpdateSelection: false));
    }

    unawaited(
      editorState.updateSelectionWithReason(
        target,
        reason: SelectionUpdateReason.uiEvent,
        customSelectionType: SelectionType.inline,
        extraInfo: null,
      ),
    );
    editorState.service.keyboardService?.enable();
    editorState.service.keyboardService?.enableKeyBoard(target);
  }

  void _deleteActiveSelection() {
    final ink = _activeInkController;
    if (_mode == CanvasEditorMode.draw &&
        ink != null &&
        ink.selectedIds.isNotEmpty) {
      ink.deleteSelection();
      return;
    }
    if (_selectedFloatingImageId != null) {
      final id = _selectedFloatingImageId!;
      _selectedFloatingImageId = null;
      _onFloatingImagesChanged(
        _activeFloatingImages.where((i) => i.id != id).toList(),
      );
      return;
    }
    if (_selectedFloatingDrawingId != null) {
      final id = _selectedFloatingDrawingId!;
      _selectedFloatingDrawingId = null;
      _onFloatingDrawingsChanged(
        _activeFloatingDrawings.where((d) => d.id != id).toList(),
      );
    }
  }

  Widget _buildSheetForPage({
    required BuildContext context,
    required int pageIndex,
    required NoteEntity? note,
    required NoteImages images,
    required double fontSize,
    required bool isCompact,
  }) {
    final theme = Theme.of(context);
    final runtime = _pages[pageIndex];
    final editorState = runtime.editorState;
    final pageConfig = _canvasState.pageConfigAt(pageIndex);
    final floatingImages = _canvasState.floatingImagesAt(pageIndex);
    final isDarkPaper = pageConfig.isDarkBackground(theme.colorScheme.surface);
    final pageTheme = isDarkPaper ? AppTheme.dark() : AppTheme.light();
    final pageWidth = pageConfig.pageWidth;
    final pageHeight = pageConfig.pageHeight;
    final horizontalPad = pageConfig.paper == DrawingPaperStyle.lined &&
            pageConfig.showMarginLine
        ? 82.0
        : 40.0;
    final lineMetrics = PaperLineMetrics.compute(
      config: pageConfig,
      requestedFontSize: fontSize,
      headerHeight: runtime.headerHeight,
    );
    final media = EditorMediaActions(
      context,
      editorState,
      images,
      onInsertFloatingImage: _insertFloatingImage,
    );
    final mediaBuilder = MediaBlockBuilder(
      editorState,
      images,
      configuration: lineMetrics.alignToLines
          ? standardBlockComponentConfiguration.copyWith(
              padding: (_) => EdgeInsets.zero,
            )
          : standardBlockComponentConfiguration,
      lineSpacing: lineMetrics.alignToLines ? lineMetrics.step : null,
      onDetachImageToCanvas: _detachLegacyImageNode,
    );
    final showActiveRing =
        _pageLayoutMode != PageLayoutMode.single && _pages.length > 1;
    final isActive = pageIndex == _activePageIndex;

    return Listener(
      key: ValueKey('sheet-page-$pageIndex'),
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _activatePageIfNeeded(pageIndex),
      child: Container(
        width: pageWidth,
        height: pageHeight,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: showActiveRing && isActive
              ? Border.all(
                  color: theme.colorScheme.primary.withValues(alpha: 0.75),
                  width: 2.0,
                )
              : null,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(
                alpha: theme.brightness == Brightness.dark ? 0.42 : 0.14,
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
                  firstLineY: lineMetrics.firstRuledLineY,
                ),
              ),
            ),
            // Camada 2: Título/Cabeçalho da folha + Editor de Texto Rico
            Theme(
              data: pageTheme,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  _activatePageIfNeeded(pageIndex);
                  final hadFloatingSelection =
                      _selectedFloatingImageId != null ||
                          _selectedFloatingDrawingId != null;
                  if (hadFloatingSelection) {
                    setState(() {
                      _selectedFloatingImageId = null;
                      _selectedFloatingDrawingId = null;
                    });
                    return;
                  }
                  if (isCompact && _mode == CanvasEditorMode.text) {
                    _focusLastTextLine(pageIndex);
                  }
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _MeasureHeight(
                      onHeight: (h) {
                        if ((runtime.headerHeight - h).abs() > 0.5 && mounted) {
                          setState(() => runtime.headerHeight = h);
                        }
                      },
                      child: pageIndex == 0
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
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
                              ],
                            )
                          : Padding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalPad,
                                16,
                                32,
                                8,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _titleController.text.trim().isEmpty
                                          ? 'Folha ${pageIndex + 1}'
                                          : '${_titleController.text.trim()} · Folha ${pageIndex + 1}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: pageTheme.textTheme.labelMedium
                                          ?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color:
                                            pageConfig.resolveMutedForeground(
                                          theme.colorScheme.surface,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${pageIndex + 1} / ${_canvasState.totalPages}',
                                    style: pageTheme.textTheme.labelSmall
                                        ?.copyWith(
                                      color: pageConfig.resolveMutedForeground(
                                        theme.colorScheme.surface,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),
                    SizedBox(height: lineMetrics.editorTopPadding),
                    Expanded(
                      child: IgnorePointer(
                        ignoring: _mode != CanvasEditorMode.text,
                        child: AppFlowyEditor(
                          key: ValueKey(
                            'editor-${widget.noteId}-p$pageIndex-$isDarkPaper-'
                            '${pageConfig.paper.key}-'
                            '${pageConfig.lineSpacing.round()}-'
                            '${fontSize.round()}',
                          ),
                          editorState: editorState,
                          editable: _mode == CanvasEditorMode.text,
                          footer: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _focusLastTextLine(pageIndex),
                            child: SizedBox(
                              height: math.max(160.0, pageHeight * 0.25),
                            ),
                          ),
                          editorStyle: _buildEditorStyle(
                            pageTheme,
                            pageConfig,
                            theme.colorScheme.surface,
                            isCompact,
                            lineMetrics,
                            horizontalPad,
                          ),
                          blockComponentBuilders: _buildBlockComponentBuilders(
                            mediaBuilder,
                            editorState,
                            lineMetrics,
                          ),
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
            // Camada 3: Imagens livres arrastáveis
            FloatingImageLayer(
              images: images,
              items: floatingImages,
              mode: _mode,
              pageWidth: pageWidth,
              pageHeight: pageHeight,
              selectedId: isActive ? _selectedFloatingImageId : null,
              onSelect: (id) {
                setState(() {
                  _activePageIndex = pageIndex;
                  _selectedFloatingImageId = id;
                  if (id != null) _selectedFloatingDrawingId = null;
                });
              },
              onChanged: (next) =>
                  _onFloatingImagesChanged(next, pageIndex: pageIndex),
              onRequestHeight: (h) =>
                  _expandPageHeight(h, pageIndex: pageIndex),
            ),
            // Camada 4: Tinta livre cobrindo 100% da folha
            PageInkLayer(
              controller: runtime.inkController,
              mode: _mode,
              pageWidth: pageWidth,
              pageHeight: pageHeight,
              isDarkBackground: isDarkPaper,
              onRequestHeight: (h) =>
                  _expandPageHeight(h, pageIndex: pageIndex),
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null || _editorState == null || _activeInkController == null) {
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
    final inkController = _activeInkController!;
    final images = NoteImages(ref.read(databaseProvider));
    final media = EditorMediaActions(
      context,
      editorState,
      images,
      onInsertFloatingImage: _insertFloatingImage,
    );
    final pageConfig = _activePageConfig;
    final pageWidth = pageConfig.pageWidth;
    final pageHeight = pageConfig.pageHeight;
    final pageBounds = Size(pageWidth, pageHeight);

    final textToolbar = EditorToolbar(
      editorState: editorState,
      mediaMenu: media.menu,
      isCompact: isCompact,
      onInsertDrawing: () => _insertFloatingDrawing(
        openImmediately: isCompact,
      ),
    );
    final inkToolbar = InkFloatingToolbar(
      controller: inkController,
      isCompact: isCompact,
      pageBounds: pageBounds,
      onOpenPaperSettings: _openPaperSheet,
    );
    final objectsToolbar = _ObjectsModeBar(
      mediaMenu: media.menu,
      isCompact: isCompact,
      onOpenPaperSettings: _openPaperSheet,
      onAddSpace: () => _expandPageHeight(pageHeight + 480),
      hasSelection: _selectedFloatingImageId != null ||
          _selectedFloatingDrawingId != null,
      onDeleteSelection: _deleteActiveSelection,
    );

    final activeToolbar = switch (_mode) {
      CanvasEditorMode.text => textToolbar,
      CanvasEditorMode.draw => inkToolbar,
      CanvasEditorMode.objects => objectsToolbar,
    };

    void zoomInShortcut() => _zoomBy(1.15, _lastViewportWidth, _lastViewportHeight);
    void zoomOutShortcut() => _zoomBy(0.87, _lastViewportWidth, _lastViewportHeight);
    void resetCenterShortcut() =>
        _fitViewport(_lastViewportWidth, viewportHeight: _lastViewportHeight);
    void centerOnlyShortcut() =>
        _centerViewport(_lastViewportWidth, _lastViewportHeight);

    return CallbackShortcuts(
      bindings: {
        // Modos da folha unificada (ativos em qualquer modo)
        const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () =>
            _setMode(CanvasEditorMode.text),
        const SingleActivator(LogicalKeyboardKey.digit2, alt: true): () =>
            _setMode(CanvasEditorMode.draw),
        const SingleActivator(LogicalKeyboardKey.digit3, alt: true): () =>
            _setMode(CanvasEditorMode.objects),
        // Zoom e centralização da folha (ativos em qualquer modo)
        const SingleActivator(LogicalKeyboardKey.equal, control: true):
            zoomInShortcut,
        const SingleActivator(LogicalKeyboardKey.equal, meta: true):
            zoomInShortcut,
        const SingleActivator(LogicalKeyboardKey.add, control: true):
            zoomInShortcut,
        const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true):
            zoomInShortcut,
        const SingleActivator(LogicalKeyboardKey.minus, control: true):
            zoomOutShortcut,
        const SingleActivator(LogicalKeyboardKey.minus, meta: true):
            zoomOutShortcut,
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true):
            zoomOutShortcut,
        const SingleActivator(LogicalKeyboardKey.digit0, control: true):
            resetCenterShortcut,
        const SingleActivator(LogicalKeyboardKey.digit0, meta: true):
            resetCenterShortcut,
        const SingleActivator(LogicalKeyboardKey.numpad0, control: true):
            resetCenterShortcut,
        const SingleActivator(LogicalKeyboardKey.keyC, alt: true):
            centerOnlyShortcut,
        const SingleActivator(
          LogicalKeyboardKey.keyP,
          control: true,
          shift: true,
        ): () => unawaited(_openPaperSheet()),
        const SingleActivator(
          LogicalKeyboardKey.keyP,
          meta: true,
          shift: true,
        ): () => unawaited(_openPaperSheet()),
        const SingleActivator(LogicalKeyboardKey.slash, control: true): () =>
            unawaited(showEditorShortcutsDialog(context)),
        const SingleActivator(LogicalKeyboardKey.slash, meta: true): () =>
            unawaited(showEditorShortcutsDialog(context)),
        const SingleActivator(LogicalKeyboardKey.semicolon, control: true):
            () => unawaited(showEditorShortcutsDialog(context)),
        const SingleActivator(LogicalKeyboardKey.semicolon, meta: true): () =>
            unawaited(showEditorShortcutsDialog(context)),
        // Navegação e criação de folhas dentro da nota
        const SingleActivator(
          LogicalKeyboardKey.keyN,
          control: true,
          alt: true,
        ): _addNewPage,
        const SingleActivator(
          LogicalKeyboardKey.keyN,
          meta: true,
          alt: true,
        ): _addNewPage,
        const SingleActivator(LogicalKeyboardKey.pageUp, alt: true): () =>
            _selectPage(_activePageIndex - 1),
        const SingleActivator(LogicalKeyboardKey.pageDown, alt: true): () =>
            _selectPage(_activePageIndex + 1),
        const SingleActivator(LogicalKeyboardKey.keyG, control: true): () =>
            unawaited(_openPageSearchSheet()),
        const SingleActivator(LogicalKeyboardKey.keyG, meta: true): () =>
            unawaited(_openPageSearchSheet()),
        // Atalhos dedicados do modo Caneta / Desenho
        if (_mode == CanvasEditorMode.draw) ...{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
              inkController.undo,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
              inkController.undo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true):
              inkController.redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): inkController.redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: true,
            shift: true,
          ): inkController.redo,
          const SingleActivator(LogicalKeyboardKey.keyP): () =>
              inkController.setTool(PageInkTool.pen),
          const SingleActivator(LogicalKeyboardKey.keyT): () =>
              inkController.setTool(PageInkTool.fountain),
          const SingleActivator(LogicalKeyboardKey.keyL): () =>
              inkController.setTool(PageInkTool.pencil),
          const SingleActivator(LogicalKeyboardKey.keyM): () =>
              inkController.setTool(PageInkTool.marker),
          const SingleActivator(LogicalKeyboardKey.keyG): () =>
              inkController.setTool(PageInkTool.fill),
          const SingleActivator(LogicalKeyboardKey.keyE): () =>
              inkController.setTool(
                inkController.tool == PageInkTool.eraserStroke
                    ? PageInkTool.eraserPrecision
                    : PageInkTool.eraserStroke,
              ),
          const SingleActivator(LogicalKeyboardKey.keyS): () =>
              inkController.setTool(PageInkTool.select),
          const SingleActivator(LogicalKeyboardKey.keyR): () =>
              inkController.setTool(PageInkTool.ruler),
          const SingleActivator(LogicalKeyboardKey.bracketLeft): () =>
              inkController.setWidth(inkController.width - 1.5),
          const SingleActivator(LogicalKeyboardKey.bracketRight): () =>
              inkController.setWidth(inkController.width + 1.5),
          const SingleActivator(LogicalKeyboardKey.keyD, control: true): () =>
              inkController.duplicateSelection(pageBounds),
          const SingleActivator(LogicalKeyboardKey.keyD, meta: true): () =>
              inkController.duplicateSelection(pageBounds),
        },
        // Atalhos dedicados do modo Mover imagens
        if (_mode == CanvasEditorMode.objects) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _nudgeSelectedImage(-4, 0),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _nudgeSelectedImage(4, 0),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              _nudgeSelectedImage(0, -4),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              _nudgeSelectedImage(0, 4),
          const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true):
              () => _nudgeSelectedImage(-16, 0),
          const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true):
              () => _nudgeSelectedImage(16, 0),
          const SingleActivator(LogicalKeyboardKey.arrowUp, shift: true): () =>
              _nudgeSelectedImage(0, -16),
          const SingleActivator(LogicalKeyboardKey.arrowDown, shift: true):
              () => _nudgeSelectedImage(0, 16),
          const SingleActivator(LogicalKeyboardKey.keyQ): () =>
              _rotateSelectedImageBy(-math.pi / 12),
          const SingleActivator(LogicalKeyboardKey.keyE): () =>
              _rotateSelectedImageBy(math.pi / 12),
          const SingleActivator(LogicalKeyboardKey.bracketLeft): () =>
              _rotateSelectedImageBy(-math.pi / 12),
          const SingleActivator(LogicalKeyboardKey.bracketRight): () =>
              _rotateSelectedImageBy(math.pi / 12),
        },
        if (_mode != CanvasEditorMode.text) ...{
          const SingleActivator(LogicalKeyboardKey.delete):
              _deleteActiveSelection,
          const SingleActivator(LogicalKeyboardKey.backspace):
              _deleteActiveSelection,
          const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
        },
      },
      child: Focus(
        focusNode: _canvasFocusNode,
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
            onShowShortcuts: () => unawaited(showEditorShortcutsDialog(context)),
            onBack: () async {
              await _flushPendingSaves();
              if (widget.onBack != null) {
                widget.onBack!();
                return;
              }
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
                  final vh = constraints.maxHeight;
                  _lastViewportHeight = vh;
                  if (!_viewportInitialized ||
                      (_lastViewportWidth - vw).abs() > 80) {
                    _lastViewportWidth = vw;
                    _viewportInitialized = true;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _fitViewport(vw, viewportHeight: vh);
                    });
                  } else {
                    _lastViewportWidth = vw;
                  }

                  final Widget pagesContent;
                  if (_pageLayoutMode == PageLayoutMode.single ||
                      _pages.length == 1) {
                    pagesContent = _buildSheetForPage(
                      context: context,
                      pageIndex: _activePageIndex,
                      note: note,
                      images: images,
                      fontSize: fontSize,
                      isCompact: isCompact,
                    );
                  } else if (_pageLayoutMode == PageLayoutMode.sideBySide) {
                    pagesContent = Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < _pages.length; i++) ...[
                          if (i > 0) const SizedBox(width: _pageGap),
                          _buildSheetForPage(
                            context: context,
                            pageIndex: i,
                            note: note,
                            images: images,
                            fontSize: fontSize,
                            isCompact: isCompact,
                          ),
                        ],
                      ],
                    );
                  } else {
                    pagesContent = Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < _pages.length; i++) ...[
                          if (i > 0) const SizedBox(height: _pageGap),
                          _buildSheetForPage(
                            context: context,
                            pageIndex: i,
                            note: note,
                            images: images,
                            fontSize: fontSize,
                            isCompact: isCompact,
                          ),
                        ],
                      ],
                    );
                  }

                  final contentSize = _layoutContentSize();
                  final visibleDrawLayers =
                      <({int pageIndex, Offset offset})>[];
                  if (_pageLayoutMode == PageLayoutMode.single ||
                      _pages.length == 1) {
                    visibleDrawLayers.add((
                      pageIndex: _activePageIndex,
                      offset: Offset.zero,
                    ));
                  } else if (_pageLayoutMode == PageLayoutMode.sideBySide) {
                    var xCursor = 0.0;
                    for (var i = 0; i < _pages.length; i++) {
                      visibleDrawLayers.add((
                        pageIndex: i,
                        offset: Offset(xCursor, 0.0),
                      ));
                      xCursor +=
                          _canvasState.pageConfigAt(i).pageWidth + _pageGap;
                    }
                  } else {
                    var yCursor = 0.0;
                    for (var i = 0; i < _pages.length; i++) {
                      visibleDrawLayers.add((
                        pageIndex: i,
                        offset: Offset(0.0, yCursor),
                      ));
                      yCursor +=
                          _canvasState.pageConfigAt(i).pageHeight + _pageGap;
                    }
                  }
                  // Desenha a folha ativa por último para manter suas alças acima.
                  visibleDrawLayers.sort((a, b) {
                    final aActive = a.pageIndex == _activePageIndex ? 1 : 0;
                    final bActive = b.pageIndex == _activePageIndex ? 1 : 0;
                    return aActive.compareTo(bActive);
                  });

                  final deskWidth = contentSize.width + _deskMarginX * 2;
                  final deskHeight =
                      contentSize.height + _deskMarginTop + _deskMarginBottom;

                  return media.dropArea(
                    Stack(
                      children: [
                        InteractiveViewer(
                          transformationController: _viewportController,
                          constrained: false,
                          minScale: _minZoomScale,
                          maxScale: _maxZoomScale,
                          boundaryMargin: const EdgeInsets.all(double.infinity),
                          panEnabled: _mode != CanvasEditorMode.draw ||
                              !inkController.drawWithFinger,
                          scaleEnabled: true,
                          child: Listener(
                            behavior: HitTestBehavior.translucent,
                            onPointerSignal: (signal) {
                              if (signal is PointerScrollEvent) {
                                GestureBinding.instance.pointerSignalResolver
                                    .register(
                                  signal,
                                  (_) => _handleDesktopScroll(signal, vw, vh),
                                );
                              }
                            },
                            child: SizedBox(
                              width: deskWidth,
                              height: deskHeight,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Positioned(
                                    left: _deskMarginX,
                                    top: _deskMarginTop,
                                    child: pagesContent,
                                  ),
                                  // Mesa livre: caixas de desenho funcionam em
                                  // qualquer posição, inclusive fora da folha.
                                  for (final entry in visibleDrawLayers)
                                    Positioned.fill(
                                      child: FloatingDrawingLayer(
                                        items: _canvasState.floatingDrawingsAt(
                                          entry.pageIndex,
                                        ),
                                        mode: _mode,
                                        pageWidth: _canvasState
                                            .pageConfigAt(entry.pageIndex)
                                            .pageWidth,
                                        pageHeight: _canvasState
                                            .pageConfigAt(entry.pageIndex)
                                            .pageHeight,
                                        originOffset: Offset(
                                          _deskMarginX + entry.offset.dx,
                                          _deskMarginTop + entry.offset.dy,
                                        ),
                                        minX: -_deskMarginX + 32.0,
                                        maxX: contentSize.width +
                                            _deskMarginX -
                                            180.0,
                                        minY: -_deskMarginTop + 64.0,
                                        maxY: contentSize.height +
                                            _deskMarginBottom -
                                            160.0,
                                        selectedId:
                                            entry.pageIndex == _activePageIndex
                                                ? _selectedFloatingDrawingId
                                                : null,
                                        isCompact: isCompact,
                                        sheetIsDark: _canvasState
                                            .pageConfigAt(entry.pageIndex)
                                            .isDarkBackground(
                                              theme.colorScheme.surface,
                                            ),
                                        autoOpenId:
                                            entry.pageIndex == _activePageIndex
                                                ? _autoOpenDrawingId
                                                : null,
                                        onAutoOpened: () {
                                          if (mounted &&
                                              _autoOpenDrawingId != null) {
                                            setState(
                                              () => _autoOpenDrawingId = null,
                                            );
                                          }
                                        },
                                        onSelect: (id) {
                                          setState(() {
                                            _activePageIndex = entry.pageIndex;
                                            _selectedFloatingDrawingId = id;
                                            if (id != null) {
                                              _selectedFloatingImageId = null;
                                            }
                                          });
                                        },
                                        onChanged: (next) =>
                                            _onFloatingDrawingsChanged(
                                          next,
                                          pageIndex: entry.pageIndex,
                                        ),
                                        onRequestHeight: (h) =>
                                            _expandPageHeight(
                                          h,
                                          pageIndex: entry.pageIndex,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // HUD inferior responsivo sem sobreposição entre folhas e zoom
                        Positioned(
                          left: isCompact ? 8 : 12,
                          right: isCompact ? 8 : 12,
                          bottom: isCompact ? 8 : 12,
                          child: Row(
                            children: [
                              Flexible(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: _PageSwitcherPill(
                                      currentIndex: _activePageIndex,
                                      totalPages: _canvasState.totalPages,
                                      layoutMode: _pageLayoutMode,
                                      orientation: _activePageConfig.orientation,
                                      isCompact: isCompact,
                                      onLayoutChanged: _setPageLayoutMode,
                                      onOrientationChanged: (o) =>
                                          _onPageConfigChanged(
                                        _activePageConfig.withOrientation(o),
                                      ),
                                      onPrevious: _activePageIndex > 0
                                          ? () =>
                                              _selectPage(_activePageIndex - 1)
                                          : null,
                                      onNext: _activePageIndex <
                                              _canvasState.totalPages - 1
                                          ? () =>
                                              _selectPage(_activePageIndex + 1)
                                          : null,
                                      onAddPage: _addNewPage,
                                      onSearchPages: () =>
                                          unawaited(_openPageSearchSheet()),
                                      onDuplicatePage: _duplicateCurrentPage,
                                      onDeletePage: _canvasState.totalPages > 1
                                          ? () =>
                                              unawaited(_deleteCurrentPage())
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: _ZoomPill(
                                      scale: _currentScale,
                                      isCompact: isCompact,
                                      onZoomOut: () => _zoomBy(0.85, vw, vh),
                                      onZoomIn: () => _zoomBy(1.18, vw, vh),
                                      onCenter: () => _centerViewport(vw, vh),
                                      onFit: () => _fitViewport(
                                        vw,
                                        viewportHeight: vh,
                                      ),
                                      onReset100: () => _fitViewport(
                                        vw,
                                        viewportHeight: vh,
                                        forceOneToOne: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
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
      ),
    );
  }

  Map<String, BlockComponentBuilder> _buildBlockComponentBuilders(
    MediaBlockBuilder mediaBuilder,
    EditorState editorState,
    PaperLineMetrics lineMetrics,
  ) {
    final builders = <String, BlockComponentBuilder>{
      ...standardBlockComponentBuilderMap,
    };
    final zeroPadConfig = lineMetrics.alignToLines
        ? standardBlockComponentConfiguration.copyWith(
            padding: (_) => EdgeInsets.zero,
          )
        : null;
    if (zeroPadConfig != null) {
      builders[ParagraphBlockKeys.type] = ParagraphBlockComponentBuilder(
        configuration: zeroPadConfig.copyWith(
          placeholderText: (_) => ' ',
        ),
      );
      builders[TodoListBlockKeys.type] = TodoListBlockComponentBuilder(
        configuration: zeroPadConfig,
        toggleChildrenTriggers: const [
          LogicalKeyboardKey.shift,
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.shiftRight,
        ],
      );
      builders[BulletedListBlockKeys.type] = BulletedListBlockComponentBuilder(
        configuration: zeroPadConfig,
      );
      builders[NumberedListBlockKeys.type] = NumberedListBlockComponentBuilder(
        configuration: zeroPadConfig,
      );
      builders[QuoteBlockKeys.type] = QuoteBlockComponentBuilder(
        configuration: zeroPadConfig,
      );
      builders[HeadingBlockKeys.type] = HeadingBlockComponentBuilder(
        configuration: zeroPadConfig,
        textStyleBuilder: lineMetrics.headingTextStyle,
      );
      builders[DividerBlockKeys.type] = DividerBlockComponentBuilder(
        configuration: standardBlockComponentConfiguration.copyWith(
          padding: (_) => EdgeInsets.symmetric(
            vertical: lineMetrics.dividerVerticalPadding,
          ),
        ),
      );
    }
    builders['study_image'] = mediaBuilder;
    builders['study_video'] = mediaBuilder;
    builders[drawingNodeType] = DrawingBlockBuilder(
      editorState,
      lineSpacing: lineMetrics.alignToLines ? lineMetrics.step : null,
      onDetachToCanvas: _detachLegacyDrawingNode,
    );
    builders[CodeBlockKeys.type] = CodeBlockComponentBuilder(
      editorState: editorState,
      configuration: zeroPadConfig ?? standardBlockComponentConfiguration,
      lineSpacing: lineMetrics.alignToLines ? lineMetrics.step : null,
    );
    return builders;
  }

  EditorStyle _buildEditorStyle(
    ThemeData pageTheme,
    NotePageConfig pageConfig,
    Color themeSurface,
    bool isCompact,
    PaperLineMetrics lineMetrics,
    double leftPad,
  ) {
    final fg = pageConfig.resolveForeground(themeSurface);
    final textConfig = TextStyleConfiguration(
      text: TextStyle(
        fontSize: lineMetrics.fontSize,
        height: lineMetrics.lineHeightRatio,
        color: fg,
      ),
      lineHeight: lineMetrics.lineHeightRatio,
      applyHeightToFirstAscent: lineMetrics.alignToLines,
      applyHeightToLastDescent: lineMetrics.alignToLines,
      leadingDistribution: TextLeadingDistribution.even,
      bold: const TextStyle(fontWeight: FontWeight.w700),
      italic: const TextStyle(fontStyle: FontStyle.italic),
      underline: const TextStyle(decoration: TextDecoration.underline),
      strikethrough: const TextStyle(decoration: TextDecoration.lineThrough),
      code: TextStyle(
        fontFamily: 'monospace',
        fontWeight: FontWeight.w500,
        fontSize: math.max(12.0, lineMetrics.fontSize - 1.0),
        color: pageConfig.isDarkBackground(themeSurface)
            ? const Color(0xFF93C5FD)
            : const Color(0xFFB91C1C),
        backgroundColor: pageConfig.isDarkBackground(themeSurface)
            ? const Color(0xFF283246)
            : const Color(0xFFE2E8F0),
      ),
      href: TextStyle(
        color: pageTheme.colorScheme.primary,
        decoration: TextDecoration.underline,
      ),
    );
    // `editorStyle.padding` é aplicado pelo AppFlowyEditor a CADA bloco da
    // lista; manter vertical = 0 evita pular linhas entre parágrafos (o espaço
    // final da folha fica no `footer`).
    final padding = EdgeInsets.fromLTRB(leftPad, 0, 32, 0);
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

/// Mede a altura real do cabeçalho da folha (título + tags) para alinhar a
/// primeira linha do texto exatamente sobre a pauta/grade/pontilhado.
class _MeasureHeight extends StatefulWidget {
  const _MeasureHeight({required this.onHeight, required this.child});

  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<_MeasureHeight> createState() => _MeasureHeightState();
}

class _MeasureHeightState extends State<_MeasureHeight> {
  double? _lastHeight;

  void _reportHeight() {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final h = box.size.height;
    if (_lastHeight == null || (_lastHeight! - h).abs() > 0.5) {
      _lastHeight = h;
      widget.onHeight(h);
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportHeight());
    return widget.child;
  }
}

class _ObjectsModeBar extends StatelessWidget {
  const _ObjectsModeBar({
    required this.mediaMenu,
    required this.onOpenPaperSettings,
    required this.onAddSpace,
    required this.hasSelection,
    required this.onDeleteSelection,
    this.isCompact = false,
  });

  final Widget mediaMenu;
  final VoidCallback onOpenPaperSettings;
  final VoidCallback onAddSpace;
  final bool hasSelection;
  final VoidCallback onDeleteSelection;
  final bool isCompact;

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
          if (!isCompact)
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

enum _PageMenuAction {
  searchPages,
  layoutSingle,
  layoutVertical,
  layoutSideBySide,
  orientationPortrait,
  orientationLandscape,
  duplicate,
  delete,
}

class _PageSwitcherPill extends StatelessWidget {
  const _PageSwitcherPill({
    required this.currentIndex,
    required this.totalPages,
    required this.layoutMode,
    required this.orientation,
    required this.isCompact,
    required this.onLayoutChanged,
    required this.onOrientationChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onAddPage,
    required this.onSearchPages,
    required this.onDuplicatePage,
    required this.onDeletePage,
  });

  final int currentIndex;
  final int totalPages;
  final PageLayoutMode layoutMode;
  final PageOrientation orientation;
  final bool isCompact;
  final ValueChanged<PageLayoutMode> onLayoutChanged;
  final ValueChanged<PageOrientation> onOrientationChanged;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onAddPage;
  final VoidCallback onSearchPages;
  final VoidCallback onDuplicatePage;
  final VoidCallback? onDeletePage;

  IconData _iconForLayout(PageLayoutMode m) => switch (m) {
        PageLayoutMode.single => LucideIcons.square,
        PageLayoutMode.vertical => LucideIcons.rows2,
        PageLayoutMode.sideBySide => LucideIcons.columns2,
      };

  PageLayoutMode _nextLayout(PageLayoutMode m) => switch (m) {
        PageLayoutMode.single => PageLayoutMode.vertical,
        PageLayoutMode.vertical => PageLayoutMode.sideBySide,
        PageLayoutMode.sideBySide => PageLayoutMode.single,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(20),
      color: scheme.surface.withValues(alpha: 0.94),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (totalPages > 1)
            IconButton(
              tooltip: 'Folha anterior (Alt+PageUp)',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
              padding: EdgeInsets.zero,
              icon: const Icon(LucideIcons.chevronLeft, size: 15),
              onPressed: onPrevious,
            ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: totalPages > 1 ? 4 : 10),
            child: Text(
              isCompact
                  ? '${currentIndex + 1}/$totalPages'
                  : 'Folha ${currentIndex + 1} / $totalPages',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (totalPages > 1)
            IconButton(
              tooltip: 'Próxima folha (Alt+PageDown)',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
              padding: EdgeInsets.zero,
              icon: const Icon(LucideIcons.chevronRight, size: 15),
              onPressed: onNext,
            ),
          if (totalPages > 1) ...[
            SizedBox(
              height: 18,
              child: VerticalDivider(width: 4, color: scheme.outlineVariant),
            ),
            if (isCompact)
              IconButton(
                tooltip: 'Exibição: ${layoutMode.label}',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
                padding: EdgeInsets.zero,
                icon: Icon(
                  _iconForLayout(layoutMode),
                  size: 15,
                  color: layoutMode == PageLayoutMode.single
                      ? scheme.onSurface
                      : scheme.primary,
                ),
                onPressed: () => onLayoutChanged(_nextLayout(layoutMode)),
              )
            else
              for (final mode in PageLayoutMode.values)
                IconButton(
                  tooltip: 'Ver folhas: ${mode.label}',
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints(minWidth: 30, minHeight: 34),
                  padding: EdgeInsets.zero,
                  isSelected: layoutMode == mode,
                  style: layoutMode == mode
                      ? IconButton.styleFrom(
                          backgroundColor: scheme.primaryContainer,
                          foregroundColor: scheme.onPrimaryContainer,
                        )
                      : null,
                  icon: Icon(_iconForLayout(mode), size: 14),
                  onPressed: () => onLayoutChanged(mode),
                ),
          ],
          if (totalPages > 1)
            IconButton(
              tooltip: 'Pesquisar folha',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
              padding: EdgeInsets.zero,
              icon: const Icon(LucideIcons.search, size: 14),
              onPressed: onSearchPages,
            ),
          SizedBox(
            height: 18,
            child: VerticalDivider(width: 4, color: scheme.outlineVariant),
          ),
          if (isCompact)
            IconButton(
              tooltip: 'Adicionar nova folha (Ctrl+Alt+N)',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 34),
              padding: EdgeInsets.zero,
              icon: const Icon(LucideIcons.filePlus, size: 15),
              onPressed: onAddPage,
            )
          else
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 34),
              ),
              onPressed: onAddPage,
              icon: const Icon(LucideIcons.filePlus, size: 14),
              label: const Text('Nova folha'),
            ),
          PopupMenuButton<_PageMenuAction>(
            tooltip: 'Opções da folha',
            padding: EdgeInsets.zero,
            icon: const Icon(LucideIcons.ellipsisVertical, size: 15),
            constraints: const BoxConstraints(minWidth: 200),
            onSelected: (action) {
              switch (action) {
                case _PageMenuAction.searchPages:
                  onSearchPages();
                case _PageMenuAction.layoutSingle:
                  onLayoutChanged(PageLayoutMode.single);
                case _PageMenuAction.layoutVertical:
                  onLayoutChanged(PageLayoutMode.vertical);
                case _PageMenuAction.layoutSideBySide:
                  onLayoutChanged(PageLayoutMode.sideBySide);
                case _PageMenuAction.orientationPortrait:
                  onOrientationChanged(PageOrientation.portrait);
                case _PageMenuAction.orientationLandscape:
                  onOrientationChanged(PageOrientation.landscape);
                case _PageMenuAction.duplicate:
                  onDuplicatePage();
                case _PageMenuAction.delete:
                  onDeletePage?.call();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: _PageMenuAction.searchPages,
                child: Text('Pesquisar folha'),
              ),
              const PopupMenuDivider(),
              CheckedPopupMenuItem(
                value: _PageMenuAction.orientationPortrait,
                checked: orientation == PageOrientation.portrait,
                child: const Text('Folha em retrato'),
              ),
              CheckedPopupMenuItem(
                value: _PageMenuAction.orientationLandscape,
                checked: orientation == PageOrientation.landscape,
                child: const Text('Folha em paisagem'),
              ),
              const PopupMenuDivider(),
              CheckedPopupMenuItem(
                value: _PageMenuAction.layoutSingle,
                checked: layoutMode == PageLayoutMode.single,
                child: const Text('Folhas individuais'),
              ),
              CheckedPopupMenuItem(
                value: _PageMenuAction.layoutVertical,
                checked: layoutMode == PageLayoutMode.vertical,
                child: const Text('Folhas uma embaixo da outra'),
              ),
              CheckedPopupMenuItem(
                value: _PageMenuAction.layoutSideBySide,
                checked: layoutMode == PageLayoutMode.sideBySide,
                child: const Text('Folhas lado a lado'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: _PageMenuAction.duplicate,
                child: Text('Duplicar esta folha'),
              ),
              PopupMenuItem(
                value: _PageMenuAction.delete,
                enabled: onDeletePage != null,
                child: const Text('Excluir esta folha'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ZoomPill extends StatelessWidget {
  const _ZoomPill({
    required this.scale,
    required this.onZoomOut,
    required this.onZoomIn,
    required this.onCenter,
    required this.onFit,
    required this.onReset100,
    this.isCompact = false,
  });

  final double scale;
  final VoidCallback onZoomOut;
  final VoidCallback onZoomIn;
  final VoidCallback onCenter;
  final VoidCallback onFit;
  final VoidCallback onReset100;
  final bool isCompact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final btnW = isCompact ? 30.0 : 34.0;
    final btnH = isCompact ? 32.0 : 34.0;
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(20),
      color: theme.colorScheme.surface.withValues(alpha: 0.94),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Diminuir zoom (Ctrl+-)',
            visualDensity: VisualDensity.compact,
            constraints: BoxConstraints(minWidth: btnW, minHeight: btnH),
            padding: EdgeInsets.zero,
            icon: const Icon(LucideIcons.zoomOut, size: 15),
            onPressed: scale <= 0.205 ? null : onZoomOut,
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.symmetric(horizontal: isCompact ? 4 : 6),
              minimumSize: Size(isCompact ? 36 : 42, btnH - 2),
            ),
            onPressed: (scale - 1.0).abs() < 0.05 ? onFit : onReset100,
            child: Text(
              '${(scale * 100).round()}%',
              key: const ValueKey('zoom-percent-label'),
              style: theme.textTheme.labelSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            tooltip: 'Aumentar zoom (Ctrl++)',
            visualDensity: VisualDensity.compact,
            constraints: BoxConstraints(minWidth: btnW, minHeight: btnH),
            padding: EdgeInsets.zero,
            icon: const Icon(LucideIcons.zoomIn, size: 15),
            onPressed: scale >= 3.995 ? null : onZoomIn,
          ),
          SizedBox(
            height: 18,
            child: VerticalDivider(
              width: isCompact ? 4 : 6,
              color: theme.colorScheme.outlineVariant,
            ),
          ),
          IconButton(
            tooltip: 'Centralizar folha (Alt+C)',
            visualDensity: VisualDensity.compact,
            constraints: BoxConstraints(minWidth: btnW, minHeight: btnH),
            padding: EdgeInsets.zero,
            icon: const Icon(LucideIcons.locateFixed, size: 15),
            onPressed: onCenter,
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
    required this.onShowShortcuts,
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
  final VoidCallback onShowShortcuts;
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
      height: isCompact ? 52 : 50,
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 4 : 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth;
          final showModeLabels = !isCompact && maxW >= 740;
          final showSubjectName = !isCompact && maxW >= 680;
          final showSaveLabel =
              !isCompact && (maxW >= 640 || saveStatus != SaveStatus.saved);

          final modeGroup = Container(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
            decoration: isCompact
                ? BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(12),
                  )
                : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ModeChipBtn(
                  tooltip: 'Modo Texto (Alt+1)',
                  icon: LucideIcons.type,
                  label: showModeLabels ? 'Texto' : null,
                  selected: mode == CanvasEditorMode.text,
                  onTap: () => onModeChanged(CanvasEditorMode.text),
                ),
                _ModeChipBtn(
                  tooltip: 'Modo Desenhar sobre a folha (Alt+2)',
                  icon: LucideIcons.penTool,
                  label: showModeLabels ? 'Caneta' : null,
                  selected: mode == CanvasEditorMode.draw,
                  onTap: () => onModeChanged(CanvasEditorMode.draw),
                ),
                _ModeChipBtn(
                  tooltip: 'Modo Mover imagens (Alt+3)',
                  icon: LucideIcons.move,
                  label: showModeLabels ? 'Mover' : null,
                  selected: mode == CanvasEditorMode.objects,
                  onTap: () => onModeChanged(CanvasEditorMode.objects),
                ),
              ],
            ),
          );

          return Row(
            children: [
              if (showBackButton)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(LucideIcons.arrowLeft, size: 19),
                  onPressed: onBack,
                ),
              if (!isCompact)
                IconButton(
                  visualDensity: VisualDensity.compact,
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
              if (note != null && showSubjectName) ...[
                CircleAvatar(radius: 4, backgroundColor: subjectColor),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    note!.subjectName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              // Seletor rápido de modo da folha unificada: Texto / Desenhar / Mover
              modeGroup,
              const Spacer(),
              IconButton(
                tooltip: 'Papel e cor de fundo (Ctrl+Shift+P)',
                visualDensity: VisualDensity.compact,
                icon: const Icon(LucideIcons.notebookText, size: 18),
                onPressed: onOpenPaperSettings,
              ),
              if (saveStatus == SaveStatus.error)
                IconButton(
                  tooltip: 'Tentar salvar novamente',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.refresh, color: color, size: 18),
                  onPressed: onRetry,
                )
              else
                Tooltip(
                  message: label,
                  child: Icon(icon, size: 14, color: color),
                ),
              if (showSaveLabel) ...[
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
                    case 'shortcuts':
                      onShowShortcuts();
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
                  if (!isCompact)
                    const PopupMenuItem(
                      value: 'shortcuts',
                      child: Text('Atalhos de teclado'),
                    ),
                  const PopupMenuItem(
                    value: 'tags',
                    child: Text('Gerenciar tags'),
                  ),
                  PopupMenuItem(
                    value: 'pin',
                    child: Text(
                      note?.isPinned == true ? 'Desafixar' : 'Fixar nota',
                    ),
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
          );
        },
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

class _PageSearchEntry {
  const _PageSearchEntry({
    required this.index,
    required this.orientation,
    required this.plainText,
    required this.imageCount,
    required this.drawingCount,
  });

  final int index;
  final PageOrientation orientation;
  final String plainText;
  final int imageCount;
  final int drawingCount;
}

class _PageSearchBody extends StatefulWidget {
  const _PageSearchBody({
    required this.entries,
    required this.currentIndex,
  });

  final List<_PageSearchEntry> entries;
  final int currentIndex;

  @override
  State<_PageSearchBody> createState() => _PageSearchBodyState();
}

class _PageSearchBodyState extends State<_PageSearchBody> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _normalize(String raw) {
    const map = {
      'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a',
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
      'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
      'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
      'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
      'ç': 'c',
    };
    final lower = raw.toLowerCase();
    final buf = StringBuffer();
    for (final ch in lower.characters) {
      buf.write(map[ch] ?? ch);
    }
    return buf.toString();
  }

  String _snippetFor(_PageSearchEntry entry, String normQuery) {
    final text = entry.plainText.replaceAll('\n', ' ').trim();
    if (text.isEmpty) {
      final parts = <String>[];
      if (entry.imageCount > 0) {
        parts.add(
          '${entry.imageCount} ${entry.imageCount == 1 ? 'imagem' : 'imagens'}',
        );
      }
      if (entry.drawingCount > 0) {
        parts.add(
          '${entry.drawingCount} ${entry.drawingCount == 1 ? 'desenho' : 'desenhos'}',
        );
      }
      return parts.isEmpty ? 'Folha em branco' : parts.join(' · ');
    }
    if (normQuery.isEmpty) {
      return text.length > 90 ? '${text.substring(0, 90)}…' : text;
    }
    final normText = _normalize(text);
    final idx = normText.indexOf(normQuery);
    if (idx < 0) {
      return text.length > 90 ? '${text.substring(0, 90)}…' : text;
    }
    final start = math.max(0, idx - 24);
    final end = math.min(text.length, idx + normQuery.length + 48);
    final prefix = start > 0 ? '…' : '';
    final suffix = end < text.length ? '…' : '';
    return '$prefix${text.substring(start, end)}$suffix';
  }

  List<_PageSearchEntry> _filtered() {
    final trimmed = _query.trim();
    if (trimmed.isEmpty) return widget.entries;
    final numMatch = int.tryParse(trimmed);
    final normQuery = _normalize(trimmed);
    final out = <_PageSearchEntry>[];
    if (numMatch != null &&
        numMatch >= 1 &&
        numMatch <= widget.entries.length) {
      out.add(widget.entries[numMatch - 1]);
    }
    for (final entry in widget.entries) {
      if (numMatch != null && entry.index == numMatch - 1) continue;
      final labelMatch = 'folha ${entry.index + 1}'.contains(normQuery) ||
          '${entry.index + 1}'.contains(normQuery);
      final textMatch = _normalize(entry.plainText).contains(normQuery);
      if (labelMatch || textMatch) {
        out.add(entry);
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final results = _filtered();
    final normQuery = _normalize(_query.trim());

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: _ctrl,
            autofocus: true,
            decoration: InputDecoration(
              prefixIcon: const Icon(LucideIcons.search, size: 17),
              hintText: 'Buscar por texto ou nº da folha (ex.: 3)...',
              isDense: true,
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Limpar busca',
                      icon: const Icon(LucideIcons.x, size: 16),
                      onPressed: () {
                        _ctrl.clear();
                        setState(() => _query = '');
                      },
                    ),
            ),
            onChanged: (v) => setState(() => _query = v),
            onSubmitted: (_) {
              if (results.isNotEmpty) {
                Navigator.of(context).pop(results.first.index);
              }
            },
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: results.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Nenhuma folha encontrada',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: results.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final entry = results[i];
                    final isCurrent = entry.index == widget.currentIndex;
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 16,
                        backgroundColor: isCurrent
                            ? theme.colorScheme.primary
                            : theme.colorScheme.surfaceContainerHighest,
                        child: Text(
                          '${entry.index + 1}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: isCurrent
                                ? theme.colorScheme.onPrimary
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                      title: Row(
                        children: [
                          Text(
                            'Folha ${entry.index + 1}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '· ${entry.orientation.label}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (isCurrent) ...[
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'Atual',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onPrimaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      subtitle: Text(
                        _snippetFor(entry, normQuery),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.of(context).pop(entry.index),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
