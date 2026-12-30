import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/layout/breakpoints.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../data/local/daos/note_dao.dart';
import '../../editor/application/note_images.dart';
import '../../editor/domain/note_page_config.dart';
import '../../editor/export/export_actions.dart';
import '../../editor/export/export_note.dart';
import '../../editor/presentation/canvas/note_sheets_gallery.dart';
import '../../subjects/domain/subject_entity.dart';
import '../../subjects/presentation/cover_drawing_dialog.dart';
import '../../subjects/presentation/subjects_providers.dart';
import '../../tags/presentation/tag_picker_dialog.dart';
import '../../tags/presentation/tags_providers.dart';
import '../domain/folder_entity.dart';
import '../domain/note_entity.dart';
import 'note_sheet_thumbnail.dart';
import 'notes_providers.dart';

/// Central visual em grade de uma matéria (inspirada em galerias como
/// Procreate/GoodNotes), exibindo miniaturas reais da 1ª folha de cada nota,
/// pastas internas, seleção múltipla, importação rápida de foto como nota e
/// criação imediata.
class SubjectNotesHub extends ConsumerStatefulWidget {
  const SubjectNotesHub({
    super.key,
    required this.subject,
    required this.notesAsync,
    required this.onRetry,
    required this.onOpenNote,
    required this.onCreateNote,
    this.onCreateNoteInFolder,
    this.leading,
    this.onBackToHome,
    this.onOpenSearch,
  });

  final SubjectEntity subject;
  final AsyncValue<List<NoteEntity>> notesAsync;
  final VoidCallback onRetry;
  final ValueChanged<NoteEntity> onOpenNote;
  final VoidCallback onCreateNote;
  final ValueChanged<String?>? onCreateNoteInFolder;
  final Widget? leading;
  final VoidCallback? onBackToHome;
  final VoidCallback? onOpenSearch;

  @override
  ConsumerState<SubjectNotesHub> createState() => _SubjectNotesHubState();
}

class _SubjectNotesHubState extends ConsumerState<SubjectNotesHub> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _filterCtrl = TextEditingController();
  String _query = '';
  String? _selectedTagId;
  String? _activeFolderId;
  bool _sortByTitle = false;
  bool _gridMode = true;
  bool _selecting = false;
  final Set<String> _selectedIds = {};

  @override
  void didUpdateWidget(covariant SubjectNotesHub oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subject.id != widget.subject.id) {
      _activeFolderId = null;
      _selectedIds.clear();
      _selecting = false;
    }
  }

  void _triggerCreateNote() {
    if (widget.onCreateNoteInFolder != null) {
      widget.onCreateNoteInFolder!(_activeFolderId);
    } else {
      widget.onCreateNote();
    }
  }

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  List<NoteEntity> _applyFilters(
    List<NoteEntity> input, {
    required bool filterByFolder,
  }) {
    final q = _query.trim().toLowerCase();
    final filtered = input.where((n) {
      if (filterByFolder && n.folderId != _activeFolderId) {
        return false;
      }
      if (_selectedTagId != null && !n.tags.any((t) => t.id == _selectedTagId)) {
        return false;
      }
      if (q.isEmpty) return true;
      return n.title.toLowerCase().contains(q) ||
          n.previewText.toLowerCase().contains(q) ||
          (n.folderName?.toLowerCase().contains(q) ?? false) ||
          n.tags.any((t) => t.name.toLowerCase().contains(q));
    }).toList();

    if (_sortByTitle) {
      filtered.sort((a, b) {
        if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    }
    return filtered;
  }

  Future<void> _importPhotoAsNote() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      Uint8List? bytes;
      String name = 'foto.png';
      final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
      if (isMobile) {
        final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          imageQuality: 90,
        );
        if (picked == null) return;
        bytes = await picked.readAsBytes();
        name = picked.name;
      } else {
        final res = await FilePicker.platform.pickFiles(
          type: FileType.image,
          withData: true,
        );
        final file = res?.files.singleOrNull;
        if (file == null) return;
        bytes = file.bytes ??
            (file.path == null ? null : await File(file.path!).readAsBytes());
        name = file.name;
      }
      if (bytes == null || !mounted) return;

      final db = ref.read(databaseProvider);
      final images = NoteImages(db);
      final mediaId = await images.import(bytes, name);
      final asset = await images.getAsset(mediaId);
      final stem = name.replaceFirst(RegExp(r'\.[^.]+$'), '').trim();
      final noteId = await ref.read(noteRepositoryProvider).createNote(
            subjectId: widget.subject.id,
            folderId: _activeFolderId,
            title: stem.isEmpty ? 'Nota com imagem' : stem,
          );
      final aspect = (asset?.widthPx != null &&
              asset?.heightPx != null &&
              asset!.heightPx! > 0)
          ? (asset.widthPx! / asset.heightPx!).clamp(0.4, 2.5)
          : 4 / 3;
      const w = 520.0;
      final h = (w / aspect).clamp(140.0, 680.0);
      final item = FloatingImageItem(
        id: _uuid.v7(),
        mediaId: mediaId,
        name: name,
        x: (kUnifiedPageWidth - w) / 2,
        y: 160,
        width: w,
        height: h,
        zIndex: 1,
      );
      await db.noteDao.saveNoteBlocks(
        noteId: noteId,
        previewText: name,
        blocks: [
          NoteBlockWriteModel(
            id: _uuid.v7(),
            type: 'paragraph',
            orderKey: '000001',
            contentJson: jsonEncode({'delta': <Object>[]}),
            plainText: '',
          ),
          NoteBlockWriteModel(
            id: _uuid.v7(),
            type: pageConfigBlockType,
            orderKey: '~00_page_config',
            contentJson: jsonEncode(const NotePageConfig().toJson()),
            plainText: '',
          ),
          NoteBlockWriteModel(
            id: item.id,
            mediaId: mediaId,
            type: canvasImageBlockType,
            orderKey: '~01_img_0000',
            contentJson: jsonEncode({...item.toJson(), 'pageIndex': 0}),
            plainText: name,
          ),
        ],
      );
      if (!mounted) return;
      final created =
          await ref.read(noteRepositoryProvider).watchNoteById(noteId).first;
      if (created != null && mounted) {
        widget.onOpenNote(created);
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Não foi possível importar foto: $e')),
        );
      }
    }
  }

  Future<void> _deleteSelectedNotes() async {
    if (_selectedIds.isEmpty) return;
    final ids = _selectedIds.toList();
    final repo = ref.read(noteRepositoryProvider);
    for (final id in ids) {
      await repo.moveToTrash(id);
    }
    if (!mounted) return;
    setState(() {
      _selectedIds.clear();
      _selecting = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${ids.length} ${ids.length == 1 ? 'nota movida' : 'notas movidas'} para a lixeira.',
        ),
        action: SnackBarAction(
          label: 'Desfazer',
          onPressed: () async {
            for (final id in ids) {
              await repo.restoreFromTrash(id);
            }
          },
        ),
      ),
    );
  }

  Future<void> _duplicateSelectedNotes() async {
    if (_selectedIds.isEmpty) return;
    final repo = ref.read(noteRepositoryProvider);
    for (final id in _selectedIds.toList()) {
      await repo.duplicateNote(id);
    }
    if (!mounted) return;
    final count = _selectedIds.length;
    setState(() {
      _selectedIds.clear();
      _selecting = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '$count ${count == 1 ? 'nota duplicada' : 'notas duplicadas'}.',
        ),
      ),
    );
  }

  Future<void> _moveSelectedNotes() async {
    if (_selectedIds.isEmpty) return;
    final subjects = ref.read(activeSubjectsProvider).valueOrNull ?? const [];
    final targetId = await _showMoveNoteDialog(
      context,
      subjects: subjects,
      currentSubjectId: widget.subject.id,
    );
    if (targetId == null || !mounted) return;
    final repo = ref.read(noteRepositoryProvider);
    for (final id in _selectedIds.toList()) {
      await repo.moveNote(noteId: id, targetSubjectId: targetId);
    }
    if (!mounted) return;
    setState(() {
      _selectedIds.clear();
      _selecting = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Notas movidas.')),
    );
  }

  Future<void> _moveSelectedNotesToFolder() async {
    if (_selectedIds.isEmpty) return;
    final folders = ref.read(foldersBySubjectProvider(widget.subject.id)).valueOrNull ??
        const <FolderEntity>[];
    final choice = await _showMoveToFolderDialog(
      context,
      subjectName: widget.subject.name,
      folders: folders,
      currentFolderId: _activeFolderId,
      onCreateFolder: () => _createFolder(returnId: true),
    );
    if (choice == null || !mounted) return;
    final targetFolderId = choice == _kRootFolderSentinel ? null : choice;
    final repo = ref.read(noteRepositoryProvider);
    for (final id in _selectedIds.toList()) {
      await repo.moveNoteToFolder(noteId: id, folderId: targetFolderId);
    }
    if (!mounted) return;
    setState(() {
      _selectedIds.clear();
      _selecting = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Notas movidas para a pasta.')),
    );
  }

  Future<String?> _createFolder({bool returnId = false}) async {
    final result = await _showFolderFormDialog(
      context,
      title: 'Nova pasta',
      defaultColorHex: widget.subject.colorHex,
    );
    if (result == null || !mounted) return null;
    final id = await ref.read(noteRepositoryProvider).createFolder(
          subjectId: widget.subject.id,
          name: result.name,
          colorHex: result.colorHex,
        );
    return returnId ? id : null;
  }

  Future<void> _editFolder(FolderEntity folder) async {
    final result = await _showFolderFormDialog(
      context,
      title: 'Editar pasta',
      initialName: folder.name,
      initialColorHex: folder.colorHex,
      defaultColorHex: widget.subject.colorHex,
    );
    if (result == null || !mounted) return;
    await ref.read(noteRepositoryProvider).updateFolder(
          folderId: folder.id,
          name: result.name,
          colorHex: result.colorHex,
        );
  }

  Future<void> _deleteFolder(FolderEntity folder) async {
    final bool? deleteNotes;
    if (folder.noteCount == 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Excluir "${folder.name}"?'),
          content: const Text('Esta pasta está vazia e será removida.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      );
      deleteNotes = ok == true ? false : null;
    } else {
      deleteNotes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Excluir "${folder.name}"?'),
          content: Text(
            'Esta pasta contém ${folder.noteCount} '
            '${folder.noteCount == 1 ? 'nota' : 'notas'}. '
            'O que deseja fazer com ${folder.noteCount == 1 ? 'ela' : 'elas'}?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Cancelar'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Manter notas na matéria'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Enviar tudo para lixeira'),
            ),
          ],
        ),
      );
    }
    if (deleteNotes == null || !mounted) return;
    await ref
        .read(noteRepositoryProvider)
        .deleteFolder(folder.id, deleteNotes: deleteNotes);
    if (!mounted) return;
    if (_activeFolderId == folder.id) {
      setState(() => _activeFolderId = null);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          deleteNotes
              ? 'Pasta "${folder.name}" e notas enviadas para a lixeira.'
              : 'Pasta "${folder.name}" removida. As notas ficaram na matéria.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCompact = Breakpoints.isCompact(context);
    final tags = ref.watch(allTagsProvider).valueOrNull ?? const [];
    final folders =
        ref.watch(foldersBySubjectProvider(widget.subject.id)).valueOrNull ??
            const <FolderEntity>[];
    final activeFolder = _activeFolderId == null
        ? null
        : folders.where((f) => f.id == _activeFolderId).firstOrNull;
    final subjectColor = SubjectPalette.parseHex(widget.subject.colorHex);

    return Column(
      children: [
        // Barra superior estilo galeria (nome à esquerda + pílula de ações + pasta + botão +)
        Padding(
          padding: EdgeInsets.fromLTRB(
            isCompact ? 8 : 14,
            12,
            isCompact ? 8 : 14,
            6,
          ),
          child: LayoutBuilder(
            builder: (context, headerConstraints) {
              final narrow = isCompact || headerConstraints.maxWidth < 480;
              return Row(
            children: [
              if (widget.leading != null) ...[
                widget.leading!,
                const SizedBox(width: 2),
              ],
              if (widget.onBackToHome != null) ...[
                IconButton(
                  tooltip: 'Voltar para Início (Matérias)',
                  visualDensity: VisualDensity.compact,
                  constraints: narrow
                      ? const BoxConstraints(minWidth: 32, minHeight: 32)
                      : null,
                  padding: narrow ? EdgeInsets.zero : null,
                  icon: const Icon(LucideIcons.arrowLeft, size: 19),
                  onPressed: widget.onBackToHome,
                ),
                const SizedBox(width: 2),
              ],
              Container(
                padding: EdgeInsets.all(narrow ? 6 : 7),
                decoration: BoxDecoration(
                  color: subjectColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  SubjectPalette.iconFor(widget.subject.iconKey),
                  color: subjectColor,
                  size: narrow ? 15 : 18,
                ),
              ),
              SizedBox(width: narrow ? 6 : 10),
              Expanded(
                child: Text(
                  widget.subject.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (narrow
                          ? theme.textTheme.titleMedium
                          : theme.textTheme.titleLarge)
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              SizedBox(width: narrow ? 4 : 8),
              // Pílula de ações rápidas (Selecionar · Capa · Foto)
              Flexible(
                flex: 0,
                child: Container(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant
                          .withValues(alpha: 0.5),
                    ),
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: narrow ? 2 : 4,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HubPillAction(
                        label: _selecting ? 'Concluir' : 'Selecionar',
                        active: _selecting,
                        compact: narrow,
                        onTap: () => setState(() {
                          _selecting = !_selecting;
                          if (!_selecting) _selectedIds.clear();
                        }),
                      ),
                      if (!narrow)
                        _HubPillAction(
                          label: 'Capa',
                          onTap: () => unawaited(
                            showSubjectCoverPickerSheet(
                              context,
                              ref,
                              widget.subject,
                            ),
                          ),
                        ),
                      _HubPillAction(
                        label: 'Foto',
                        compact: narrow,
                        onTap: () => unawaited(_importPhotoAsNote()),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: narrow ? 2 : 6),
              IconButton(
                tooltip: 'Nova pasta',
                visualDensity: VisualDensity.compact,
                constraints: BoxConstraints(
                  minWidth: narrow ? 30 : 40,
                  minHeight: narrow ? 30 : 40,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(LucideIcons.folderPlus, size: narrow ? 17 : 20),
                onPressed: () => unawaited(_createFolder()),
              ),
              SizedBox(width: narrow ? 2 : 4),
              Material(
                color: theme.colorScheme.primary,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Nova nota (Ctrl+N)',
                  visualDensity: VisualDensity.compact,
                  constraints: BoxConstraints(
                    minWidth: narrow ? 32 : 40,
                    minHeight: narrow ? 32 : 40,
                  ),
                  padding: EdgeInsets.zero,
                  color: theme.colorScheme.onPrimary,
                  icon: Icon(LucideIcons.plus, size: narrow ? 18 : 20),
                  onPressed: _triggerCreateNote,
                ),
              ),
            ],
          );
            },
          ),
        ),
        // Breadcrumb quando dentro de uma pasta
        if (activeFolder != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
            child: Row(
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  icon: const Icon(LucideIcons.chevronLeft, size: 16),
                  label: Text(widget.subject.name),
                  onPressed: () => setState(() => _activeFolderId = null),
                ),
                const Text(' / '),
                Icon(
                  LucideIcons.folderOpen,
                  size: 15,
                  color: SubjectPalette.parseHex(
                    activeFolder.colorHex ?? widget.subject.colorHex,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${activeFolder.name} (${activeFolder.noteCount})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Renomear ou mudar cor da pasta',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(LucideIcons.pencil, size: 15),
                  onPressed: () => unawaited(_editFolder(activeFolder)),
                ),
                IconButton(
                  tooltip: 'Excluir pasta',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    LucideIcons.trash2,
                    size: 15,
                    color: theme.colorScheme.error,
                  ),
                  onPressed: () => unawaited(_deleteFolder(activeFolder)),
                ),
              ],
            ),
          ),
        // Barra contextual de seleção múltipla
        if (_selecting)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${_selectedIds.length} selecionada${_selectedIds.length == 1 ? '' : 's'}',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                TextButton.icon(
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () => unawaited(_duplicateSelectedNotes()),
                  icon: const Icon(LucideIcons.copy, size: 15),
                  label: const Text('Duplicar'),
                ),
                TextButton.icon(
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () => unawaited(_moveSelectedNotesToFolder()),
                  icon: const Icon(LucideIcons.folder, size: 15),
                  label: const Text('Pasta'),
                ),
                TextButton.icon(
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () => unawaited(_moveSelectedNotes()),
                  icon: const Icon(LucideIcons.folderInput, size: 15),
                  label: const Text('Matéria'),
                ),
                TextButton.icon(
                  onPressed: _selectedIds.isEmpty
                      ? null
                      : () => unawaited(_deleteSelectedNotes()),
                  icon: Icon(
                    LucideIcons.trash2,
                    size: 15,
                    color: theme.colorScheme.error,
                  ),
                  label: Text(
                    'Lixeira',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ],
            ),
          ),
        // Busca local + ordenação + alternar grade/lista
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    controller: _filterCtrl,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: 'Filtrar notas de ${widget.subject.name}...',
                      prefixIcon: const Icon(LucideIcons.search, size: 15),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(LucideIcons.x, size: 14),
                              onPressed: () {
                                _filterCtrl.clear();
                                setState(() => _query = '');
                              },
                            ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 0),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: _sortByTitle
                    ? 'Ordenar por mais recentes'
                    : 'Ordenar por título (A-Z)',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _sortByTitle
                      ? LucideIcons.arrowDownAZ
                      : LucideIcons.clock,
                  size: 18,
                ),
                onPressed: () => setState(() => _sortByTitle = !_sortByTitle),
              ),
              IconButton(
                tooltip: _gridMode ? 'Ver em lista' : 'Ver em galeria',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  _gridMode ? LucideIcons.list : LucideIcons.layoutGrid,
                  size: 18,
                ),
                onPressed: () => setState(() => _gridMode = !_gridMode),
              ),
              if (widget.onOpenSearch != null)
                IconButton(
                  tooltip: 'Busca global (Ctrl+K)',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(LucideIcons.globe, size: 18),
                  onPressed: widget.onOpenSearch,
                ),
            ],
          ),
        ),
        if (tags.isNotEmpty)
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    visualDensity: VisualDensity.compact,
                    label: const Text('Todas'),
                    selected: _selectedTagId == null,
                    onSelected: (_) => setState(() => _selectedTagId = null),
                  ),
                ),
                ...tags.map(
                  (tag) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      visualDensity: VisualDensity.compact,
                      avatar: CircleAvatar(
                        backgroundColor: SubjectPalette.parseHex(tag.colorHex),
                        radius: 4,
                      ),
                      label: Text('#${tag.name}'),
                      selected: _selectedTagId == tag.id,
                      onSelected: (selected) => setState(
                        () => _selectedTagId = selected ? tag.id : null,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 4),
        // Grade / Lista de notas com miniaturas reais
        Expanded(
          child: widget.notesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => EmptyState(
              icon: LucideIcons.triangleAlert,
              title: 'Erro ao carregar notas',
              subtitle: '$err',
              actionLabel: 'Tentar novamente',
              onAction: widget.onRetry,
            ),
            data: (allNotes) {
              final hasFilter = _query.isNotEmpty || _selectedTagId != null;
              final showFoldersSection =
                  activeFolder == null && !hasFilter && folders.isNotEmpty;
              final notes = _applyFilters(
                allNotes,
                filterByFolder: !hasFilter || activeFolder != null,
              );
              if (notes.isEmpty && !showFoldersSection) {
                return EmptyState(
                  icon: hasFilter ? LucideIcons.searchX : LucideIcons.fileText,
                  title: hasFilter
                      ? 'Nenhuma nota encontrada'
                      : (activeFolder != null
                          ? 'Pasta "${activeFolder.name}" vazia'
                          : 'Nenhuma nota em ${widget.subject.name}'),
                  subtitle: hasFilter
                      ? 'Tente limpar a busca ou trocar o filtro de tag.'
                      : (activeFolder != null
                          ? 'Toque no botão + para criar uma nota dentro desta pasta.'
                          : 'Toque no botão + para criar a primeira nota desta matéria.'),
                  actionLabel: hasFilter ? 'Limpar filtros' : 'Criar nota',
                  onAction: hasFilter
                      ? () {
                          _filterCtrl.clear();
                          setState(() {
                            _query = '';
                            _selectedTagId = null;
                          });
                        }
                      : _triggerCreateNote,
                );
              }

              Widget? foldersHeader;
              if (showFoldersSection) {
                foldersHeader = Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pastas',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final folder in folders)
                            _FolderCard(
                              folder: folder,
                              fallbackColorHex: widget.subject.colorHex,
                              onTap: () =>
                                  setState(() => _activeFolderId = folder.id),
                              onEdit: () => unawaited(_editFolder(folder)),
                              onDelete: () => unawaited(_deleteFolder(folder)),
                            ),
                        ],
                      ),
                      if (notes.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text(
                          'Notas na matéria',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }

              if (!_gridMode) {
                return ListView(
                  padding: const EdgeInsets.fromLTRB(0, 4, 0, 84),
                  children: [
                    if (foldersHeader != null) foldersHeader,
                    for (final n in notes)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: _HubNoteListTile(
                          note: n,
                          selecting: _selecting,
                          selected: _selectedIds.contains(n.id),
                          onTap: () => _onCardTap(n),
                          onLongPress: () => _toggleSelection(n.id),
                          onAction: (a) => unawaited(_handleNoteAction(a, n)),
                        ),
                      ),
                  ],
                );
              }

              final scaler = MediaQuery.textScalerOf(context);
              final labelBlockH =
                  scaler.scale(14) * 3.0 + scaler.scale(12) * 1.5 + 16;

              return LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  final cols = w >= 1200
                      ? 5
                      : w >= 900
                          ? 4
                          : w >= 580
                              ? 3
                              : 2;
                  final tileW = (w - 32 - (cols - 1) * 18) / cols;
                  final thumbH = (tileW * 1.28).clamp(136.0, 260.0);

                  return CustomScrollView(
                    slivers: [
                      if (foldersHeader != null)
                        SliverToBoxAdapter(child: foldersHeader),
                      if (notes.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 84),
                          sliver: SliverGrid(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              crossAxisSpacing: 18,
                              mainAxisSpacing: 20,
                              mainAxisExtent: thumbH + labelBlockH,
                            ),
                            delegate: SliverChildBuilderDelegate(
                              (_, i) => _HubNoteGridCard(
                                note: notes[i],
                                thumbHeight: thumbH,
                                selecting: _selecting,
                                selected: _selectedIds.contains(notes[i].id),
                                onTap: () => _onCardTap(notes[i]),
                                onLongPress: () =>
                                    _toggleSelection(notes[i].id),
                                onViewSheets: () => unawaited(
                                  _openNoteSheetsGallery(notes[i]),
                                ),
                                onAction: (a) =>
                                    unawaited(_handleNoteAction(a, notes[i])),
                              ),
                              childCount: notes.length,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  void _onCardTap(NoteEntity note) {
    if (_selecting) {
      _toggleSelection(note.id);
      return;
    }
    widget.onOpenNote(note);
  }

  void _toggleSelection(String noteId) {
    setState(() {
      _selecting = true;
      if (!_selectedIds.remove(noteId)) {
        _selectedIds.add(noteId);
      }
    });
  }

  Future<void> _openNoteSheetsGallery(NoteEntity note) async {
    final picked = await showNoteSheetsGalleryFromDb(
      context,
      ref,
      note: note,
    );
    if (picked == null || !mounted) return;
    ref.read(requestedNotePageIndexProvider.notifier).state = (
      noteId: note.id,
      pageIndex: picked,
    );
    widget.onOpenNote(note);
  }

  Future<void> _handleNoteAction(String action, NoteEntity note) async {
    final repo = ref.read(noteRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      switch (action) {
        case 'sheets':
          await _openNoteSheetsGallery(note);
        case 'rename':
          final nextTitle =
              await _showRenameNoteDialog(context, currentTitle: note.title);
          if (nextTitle != null) await repo.renameNote(note.id, nextTitle);
        case 'pin':
          await repo.togglePinNote(note.id, isPinned: !note.isPinned);
        case 'duplicate':
          final copyId = await repo.duplicateNote(note.id);
          if (!mounted) return;
          final copy = await repo.watchNoteById(copyId).first;
          if (copy != null && mounted) widget.onOpenNote(copy);
        case 'move_folder':
          final folders = ref
                  .read(foldersBySubjectProvider(note.subjectId))
                  .valueOrNull ??
              const <FolderEntity>[];
          final choice = await _showMoveToFolderDialog(
            context,
            subjectName: widget.subject.name,
            folders: folders,
            currentFolderId: note.folderId,
            onCreateFolder: () => _createFolder(returnId: true),
          );
          if (choice != null) {
            await repo.moveNoteToFolder(
              noteId: note.id,
              folderId: choice == _kRootFolderSentinel ? null : choice,
            );
          }
        case 'move':
          final subjects =
              ref.read(activeSubjectsProvider).valueOrNull ?? const [];
          final targetId = await _showMoveNoteDialog(
            context,
            subjects: subjects,
            currentSubjectId: note.subjectId,
          );
          if (targetId != null) {
            await repo.moveNote(noteId: note.id, targetSubjectId: targetId);
          }
        case 'tags':
          await showTagPickerDialog(
            context,
            noteId: note.id,
            initialSelectedIds: note.tags.map((t) => t.id).toSet(),
          );
        case 'pdf':
          await exportNoteWithPicker(
            context,
            ref,
            noteId: note.id,
            format: ExportFormat.pdf,
          );
        case 'markdown':
          await exportNoteWithPicker(
            context,
            ref,
            noteId: note.id,
            format: ExportFormat.markdown,
          );
        case 'delete':
          await repo.moveToTrash(note.id);
          if (!mounted) return;
          messenger.showSnackBar(
            SnackBar(
              content: Text('Nota "${note.title}" movida para a lixeira.'),
              action: SnackBarAction(
                label: 'Desfazer',
                onPressed: () => unawaited(repo.restoreFromTrash(note.id)),
              ),
            ),
          );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Erro na operação: $e')),
        );
      }
    }
  }
}

class _HubPillAction extends StatelessWidget {
  const _HubPillAction({
    required this.label,
    required this.onTap,
    this.active = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: active ? scheme.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 6 : 11,
            vertical: compact ? 5 : 6,
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontSize: compact ? 11.5 : null,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active
                      ? scheme.onPrimaryContainer
                      : scheme.onSurface,
                ),
          ),
        ),
      ),
    );
  }
}

class _HubNoteGridCard extends ConsumerWidget {
  const _HubNoteGridCard({
    required this.note,
    required this.thumbHeight,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onViewSheets,
    required this.onAction,
  });

  final NoteEntity note;
  final double thumbHeight;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onViewSheets;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final updatedMs = note.updatedAt.millisecondsSinceEpoch;
    final snap = ref
        .watch(noteThumbnailProvider((noteId: note.id, updatedAtMs: updatedMs)))
        .valueOrNull;
    final pageCount = snap?.pageCount ?? 1;
    final date = DateFormat('dd/MM', 'pt_BR').format(note.updatedAt.toLocal());

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: thumbHeight,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: selected
                          ? Border.all(
                              color: theme.colorScheme.primary,
                              width: 2.5,
                            )
                          : Border.all(
                              color: theme.colorScheme.outlineVariant
                                  .withValues(alpha: 0.35),
                            ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: theme.brightness == Brightness.dark
                                ? 0.35
                                : 0.12,
                          ),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: NoteSheetThumbnail(
                      noteId: note.id,
                      updatedAtMs: updatedMs,
                      title: note.title,
                      previewText: note.previewText,
                      borderRadius: 11,
                    ),
                  ),
                ),
                if (note.isPinned)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        LucideIcons.pin,
                        size: 12,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                if (selecting)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: CircleAvatar(
                      radius: 12,
                      backgroundColor: selected
                          ? theme.colorScheme.primary
                          : theme.colorScheme.surface.withValues(alpha: 0.9),
                      child: Icon(
                        selected ? LucideIcons.check : LucideIcons.circle,
                        size: 14,
                        color: selected
                            ? theme.colorScheme.onPrimary
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Material(
                      color: theme.colorScheme.surface.withValues(alpha: 0.86),
                      shape: const CircleBorder(),
                      child: _HubNoteMenu(
                        isPinned: note.isPinned,
                        onSelected: onAction,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            note.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Tooltip(
            message: 'Ver todas as folhas',
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onViewSheets,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      LucideIcons.layoutGrid,
                      size: 11,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '$pageCount ${pageCount == 1 ? 'folha' : 'folhas'} · $date',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 11.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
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

class _HubNoteListTile extends StatelessWidget {
  const _HubNoteListTile({
    required this.note,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onAction,
  });

  final NoteEntity note;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final date = DateFormat('dd/MM', 'pt_BR').format(note.updatedAt.toLocal());
    return Card(
      child: ListTile(
        selected: selected,
        leading: SizedBox(
          width: 40,
          height: 50,
          child: NoteSheetThumbnail(
            noteId: note.id,
            updatedAtMs: note.updatedAt.millisecondsSinceEpoch,
            title: note.title,
            previewText: note.previewText,
            borderRadius: 6,
          ),
        ),
        title: Text(
          note.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          note.previewText.isEmpty ? date : '${note.previewText} · $date',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: selecting
            ? Checkbox(value: selected, onChanged: (_) => onTap())
            : _HubNoteMenu(isPinned: note.isPinned, onSelected: onAction),
        onTap: onTap,
        onLongPress: onLongPress,
      ),
    );
  }
}

class _HubNoteMenu extends StatelessWidget {
  const _HubNoteMenu({
    required this.isPinned,
    required this.onSelected,
  });

  final bool isPinned;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      iconSize: 17,
      tooltip: 'Opções da nota',
      onSelected: onSelected,
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'sheets',
          child: Text('Ver todas as folhas'),
        ),
        const PopupMenuItem(value: 'rename', child: Text('Renomear')),
        PopupMenuItem(
          value: 'pin',
          child: Text(isPinned ? 'Desafixar' : 'Fixar nota'),
        ),
        const PopupMenuItem(value: 'duplicate', child: Text('Duplicar')),
        const PopupMenuItem(
          value: 'move_folder',
          child: Text('Mover para pasta'),
        ),
        const PopupMenuItem(value: 'move', child: Text('Mover para matéria')),
        const PopupMenuItem(value: 'tags', child: Text('Gerenciar tags')),
        const PopupMenuItem(value: 'pdf', child: Text('Exportar PDF')),
        const PopupMenuItem(value: 'markdown', child: Text('Exportar Markdown')),
        const PopupMenuItem(value: 'delete', child: Text('Mover para lixeira')),
      ],
    );
  }
}

Future<String?> _showRenameNoteDialog(
  BuildContext context, {
  required String currentTitle,
}) async {
  final ctrl = TextEditingController(text: currentTitle);
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Renomear nota'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Título'),
        onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
          child: const Text('Salvar'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (result == null || result.isEmpty) return null;
  return result;
}

Future<String?> _showMoveNoteDialog(
  BuildContext context, {
  required List<SubjectEntity> subjects,
  required String currentSubjectId,
}) {
  final options = subjects.where((s) => s.id != currentSubjectId).toList();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Mover para outra matéria'),
      content: options.isEmpty
          ? const Text('Crie outra matéria ativa para mover esta nota.')
          : SizedBox(
              width: 320,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (_, i) {
                  final s = options[i];
                  return ListTile(
                    leading: Icon(
                      SubjectPalette.iconFor(s.iconKey),
                      color: SubjectPalette.parseHex(s.colorHex),
                    ),
                    title: Text(s.name),
                    onTap: () => Navigator.of(ctx).pop(s.id),
                  );
                },
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancelar'),
        ),
      ],
    ),
  );
}

const String _kRootFolderSentinel = '__root__';

class _FolderCard extends StatelessWidget {
  const _FolderCard({
    required this.folder,
    required this.fallbackColorHex,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final FolderEntity folder;
  final String fallbackColorHex;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = SubjectPalette.parseHex(folder.colorHex ?? fallbackColorHex);
    return SizedBox(
      width: 210,
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('folder-card-${folder.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(LucideIcons.folder, size: 18, color: color),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${folder.noteCount} ${folder.noteCount == 1 ? 'nota' : 'notas'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Opções da pasta',
                  padding: EdgeInsets.zero,
                  iconSize: 16,
                  onSelected: (v) {
                    if (v == 'open') onTap();
                    if (v == 'edit') onEdit();
                    if (v == 'delete') onDelete();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'open', child: Text('Abrir pasta')),
                    PopupMenuItem(
                      value: 'edit',
                      child: Text('Renomear ou cor'),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text('Excluir pasta'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<({String name, String? colorHex})?> _showFolderFormDialog(
  BuildContext context, {
  required String title,
  String initialName = '',
  String? initialColorHex,
  required String defaultColorHex,
}) {
  return showDialog<({String name, String? colorHex})>(
    context: context,
    builder: (_) => _FolderFormDialog(
      title: title,
      initialName: initialName,
      initialColorHex: initialColorHex,
    ),
  );
}

class _FolderFormDialog extends StatefulWidget {
  const _FolderFormDialog({
    required this.title,
    required this.initialName,
    this.initialColorHex,
  });

  final String title;
  final String initialName;
  final String? initialColorHex;

  @override
  State<_FolderFormDialog> createState() => _FolderFormDialogState();
}

class _FolderFormDialogState extends State<_FolderFormDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialName);
  late String? _selectedColor = widget.initialColorHex;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final clean = _ctrl.text.trim();
    if (clean.isEmpty) return;
    Navigator.of(context).pop((name: clean, colorHex: _selectedColor));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('folder-name-input'),
              controller: _ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Nome da pasta',
                hintText: 'Ex.: Listas de exercícios, Revisão...',
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 14),
            Text(
              'Cor da pasta',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Da matéria'),
                  visualDensity: VisualDensity.compact,
                  selected: _selectedColor == null,
                  onSelected: (_) => setState(() => _selectedColor = null),
                ),
                for (final hex in SubjectPalette.colorHexes)
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() => _selectedColor = hex),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: SubjectPalette.parseHex(hex),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _selectedColor == hex
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('folder-save-btn'),
          onPressed: _submit,
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

Future<String?> _showMoveToFolderDialog(
  BuildContext context, {
  required String subjectName,
  required List<FolderEntity> folders,
  required String? currentFolderId,
  required Future<String?> Function() onCreateFolder,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Mover para pasta'),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(LucideIcons.layoutGrid),
                title: Text('Raiz de $subjectName'),
                selected: currentFolderId == null,
                onTap: () => Navigator.of(ctx).pop(_kRootFolderSentinel),
              ),
              for (final f in folders)
                ListTile(
                  leading: Icon(
                    LucideIcons.folder,
                    color: f.colorHex == null
                        ? null
                        : SubjectPalette.parseHex(f.colorHex!),
                  ),
                  title: Text(f.name),
                  trailing: Text('${f.noteCount}'),
                  selected: currentFolderId == f.id,
                  onTap: () => Navigator.of(ctx).pop(f.id),
                ),
              const Divider(),
              ListTile(
                leading: const Icon(LucideIcons.folderPlus),
                title: const Text('Criar nova pasta...'),
                onTap: () async {
                  Navigator.of(ctx).pop(await onCreateFolder());
                },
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
      ],
    ),
  );
}
