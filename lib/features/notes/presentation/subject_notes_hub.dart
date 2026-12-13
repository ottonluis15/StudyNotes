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
import '../../subjects/domain/subject_entity.dart';
import '../../subjects/presentation/cover_drawing_dialog.dart';
import '../../subjects/presentation/subjects_providers.dart';
import '../../tags/presentation/tag_picker_dialog.dart';
import '../../tags/presentation/tags_providers.dart';
import '../domain/note_entity.dart';
import 'note_sheet_thumbnail.dart';

/// Central visual em grade de uma matéria (inspirada em galerias como
/// Procreate/GoodNotes), exibindo miniaturas reais da 1ª folha de cada nota,
/// seleção múltipla, importação rápida de foto como nota e criação imediata.
class SubjectNotesHub extends ConsumerStatefulWidget {
  const SubjectNotesHub({
    super.key,
    required this.subject,
    required this.notesAsync,
    required this.onRetry,
    required this.onOpenNote,
    required this.onCreateNote,
    this.leading,
    this.onBackToHome,
    this.onOpenSearch,
  });

  final SubjectEntity subject;
  final AsyncValue<List<NoteEntity>> notesAsync;
  final VoidCallback onRetry;
  final ValueChanged<NoteEntity> onOpenNote;
  final VoidCallback onCreateNote;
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
  bool _sortByTitle = false;
  bool _gridMode = true;
  bool _selecting = false;
  final Set<String> _selectedIds = {};

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  List<NoteEntity> _applyFilters(List<NoteEntity> input) {
    final q = _query.trim().toLowerCase();
    final filtered = input.where((n) {
      if (_selectedTagId != null && !n.tags.any((t) => t.id == _selectedTagId)) {
        return false;
      }
      if (q.isEmpty) return true;
      return n.title.toLowerCase().contains(q) ||
          n.previewText.toLowerCase().contains(q) ||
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCompact = Breakpoints.isCompact(context);
    final tags = ref.watch(allTagsProvider).valueOrNull ?? const [];
    final subjectColor = SubjectPalette.parseHex(widget.subject.colorHex);

    return Column(
      children: [
        // Barra superior estilo galeria (nome à esquerda + pílula de ações + botão +)
        Padding(
          padding: EdgeInsets.fromLTRB(
            isCompact ? 12 : 16,
            12,
            isCompact ? 12 : 16,
            6,
          ),
          child: Row(
            children: [
              if (widget.leading != null) ...[
                widget.leading!,
                const SizedBox(width: 2),
              ],
              if (widget.onBackToHome != null) ...[
                IconButton(
                  tooltip: 'Voltar para Início (Matérias)',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(LucideIcons.arrowLeft, size: 19),
                  onPressed: widget.onBackToHome,
                ),
                const SizedBox(width: 2),
              ],
              Container(
                padding: EdgeInsets.all(isCompact ? 6 : 7),
                decoration: BoxDecoration(
                  color: subjectColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  SubjectPalette.iconFor(widget.subject.iconKey),
                  color: subjectColor,
                  size: isCompact ? 16 : 18,
                ),
              ),
              SizedBox(width: isCompact ? 8 : 10),
              Expanded(
                child: Text(
                  widget.subject.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (isCompact
                          ? theme.textTheme.titleMedium
                          : theme.textTheme.titleLarge)
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              SizedBox(width: isCompact ? 6 : 8),
              // Pílula de ações rápidas (Selecionar · Capa · Foto) igual à referência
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
                    horizontal: isCompact ? 2 : 4,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HubPillAction(
                        label: _selecting ? 'Concluir' : 'Selecionar',
                        active: _selecting,
                        compact: isCompact,
                        onTap: () => setState(() {
                          _selecting = !_selecting;
                          if (!_selecting) _selectedIds.clear();
                        }),
                      ),
                      if (!isCompact)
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
                        compact: isCompact,
                        onTap: () => unawaited(_importPhotoAsNote()),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: isCompact ? 6 : 8),
              Material(
                color: theme.colorScheme.primary,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Nova nota (Ctrl+N)',
                  visualDensity:
                      isCompact ? VisualDensity.compact : VisualDensity.standard,
                  color: theme.colorScheme.onPrimary,
                  icon: Icon(LucideIcons.plus, size: isCompact ? 18 : 20),
                  onPressed: widget.onCreateNote,
                ),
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
                      : () => unawaited(_moveSelectedNotes()),
                  icon: const Icon(LucideIcons.folderInput, size: 15),
                  label: const Text('Mover'),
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
              final notes = _applyFilters(allNotes);
              if (notes.isEmpty) {
                final hasFilter = _query.isNotEmpty || _selectedTagId != null;
                return EmptyState(
                  icon: hasFilter ? LucideIcons.searchX : LucideIcons.fileText,
                  title: hasFilter
                      ? 'Nenhuma nota encontrada'
                      : 'Nenhuma nota em ${widget.subject.name}',
                  subtitle: hasFilter
                      ? 'Tente limpar a busca ou trocar o filtro de tag.'
                      : 'Toque no botão + para criar a primeira nota desta matéria.',
                  actionLabel: hasFilter ? 'Limpar filtros' : 'Criar nota',
                  onAction: hasFilter
                      ? () {
                          _filterCtrl.clear();
                          setState(() {
                            _query = '';
                            _selectedTagId = null;
                          });
                        }
                      : widget.onCreateNote,
                );
              }

              if (!_gridMode) {
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 84),
                  itemCount: notes.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _HubNoteListTile(
                    note: notes[i],
                    selecting: _selecting,
                    selected: _selectedIds.contains(notes[i].id),
                    onTap: () => _onCardTap(notes[i]),
                    onLongPress: () => _toggleSelection(notes[i].id),
                    onAction: (a) => unawaited(_handleNoteAction(a, notes[i])),
                  ),
                );
              }

              final scaler = MediaQuery.textScalerOf(context);
              final labelBlockH = scaler.scale(14) * 3.0 + scaler.scale(12) * 1.5 + 16;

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

                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 84),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      crossAxisSpacing: 18,
                      mainAxisSpacing: 20,
                      mainAxisExtent: thumbH + labelBlockH,
                    ),
                    itemCount: notes.length,
                    itemBuilder: (_, i) => _HubNoteGridCard(
                      note: notes[i],
                      thumbHeight: thumbH,
                      selecting: _selecting,
                      selected: _selectedIds.contains(notes[i].id),
                      onTap: () => _onCardTap(notes[i]),
                      onLongPress: () => _toggleSelection(notes[i].id),
                      onAction: (a) => unawaited(_handleNoteAction(a, notes[i])),
                    ),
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

  Future<void> _handleNoteAction(String action, NoteEntity note) async {
    final repo = ref.read(noteRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      switch (action) {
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
            horizontal: compact ? 8 : 11,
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
    required this.onAction,
  });

  final NoteEntity note;
  final double thumbHeight;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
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
          Text(
            '$pageCount ${pageCount == 1 ? 'folha' : 'folhas'} · $date',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 11.5,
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
        const PopupMenuItem(value: 'rename', child: Text('Renomear')),
        PopupMenuItem(
          value: 'pin',
          child: Text(isPinned ? 'Desafixar' : 'Fixar nota'),
        ),
        const PopupMenuItem(value: 'duplicate', child: Text('Duplicar')),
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
