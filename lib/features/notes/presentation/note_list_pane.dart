import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../data/local/daos/note_dao.dart';
import '../../subjects/presentation/subjects_providers.dart';
import '../../tags/presentation/tag_picker_dialog.dart';
import '../../tags/presentation/tags_providers.dart';
import '../domain/note_entity.dart';
import 'notes_providers.dart';

/// Painel reutilizável de lista de notas (desktop central e tela mobile),
/// com filtro de tags, busca local, ordenação, drag-and-drop e CRUD completo.
class NoteListPane extends ConsumerWidget {
  const NoteListPane({
    super.key,
    required this.notesAsync,
    required this.headerTitle,
    required this.onNoteTap,
    required this.onCreateNote,
    this.onRetry,
    this.subjectId,
    this.selectedNoteId,
    this.enableDragToMove = false,
  });

  final AsyncValue<List<NoteEntity>> notesAsync;
  final String headerTitle;
  final ValueChanged<NoteEntity> onNoteTap;
  final VoidCallback? onCreateNote;
  final VoidCallback? onRetry;
  final String? subjectId;
  final String? selectedNoteId;
  final bool enableDragToMove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final sortOrder = ref.watch(noteSortOrderProvider);
    final selectedTagId = ref.watch(noteListTagFilterProvider);
    final quickQuery =
        ref.watch(noteListQuickQueryProvider).trim().toLowerCase();
    final tagsAsync = subjectId != null
        ? ref.watch(subjectTagsProvider(subjectId!))
        : ref.watch(allTagsProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  headerTitle,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              PopupMenuButton<NoteSortOrder>(
                tooltip: 'Ordenar notas',
                icon: const Icon(LucideIcons.arrowUpDown, size: 17),
                initialValue: sortOrder,
                onSelected: (v) =>
                    ref.read(noteSortOrderProvider.notifier).state = v,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: NoteSortOrder.updatedDesc,
                    child: Text('Última edição'),
                  ),
                  PopupMenuItem(
                    value: NoteSortOrder.createdDesc,
                    child: Text('Data de criação'),
                  ),
                  PopupMenuItem(
                    value: NoteSortOrder.titleAsc,
                    child: Text('Título (A–Z)'),
                  ),
                ],
              ),
              if (onCreateNote != null)
                IconButton.filledTonal(
                  tooltip: 'Nova nota (Ctrl+N)',
                  icon: const Icon(LucideIcons.plus, size: 17),
                  onPressed: onCreateNote,
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: TextField(
            onChanged: (v) =>
                ref.read(noteListQuickQueryProvider.notifier).state = v,
            decoration: const InputDecoration(
              hintText: 'Filtrar nesta lista...',
              prefixIcon: Icon(LucideIcons.search, size: 16),
              isDense: true,
            ),
          ),
        ),
        tagsAsync.maybeWhen(
          data: (tags) {
            if (tags.isEmpty) return const SizedBox.shrink();
            return SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      label: const Text('Todas'),
                      selected: selectedTagId == null,
                      onSelected: (_) =>
                          ref.read(noteListTagFilterProvider.notifier).state =
                              null,
                    ),
                  ),
                  ...tags.map((tag) {
                    final active = selectedTagId == tag.id;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        avatar: CircleAvatar(
                          backgroundColor:
                              SubjectPalette.parseHex(tag.colorHex),
                          radius: 4,
                        ),
                        label: Text(tag.name),
                        selected: active,
                        onSelected: (_) => ref
                            .read(noteListTagFilterProvider.notifier)
                            .state = active ? null : tag.id,
                      ),
                    );
                  }),
                ],
              ),
            );
          },
          orElse: () => const SizedBox.shrink(),
        ),
        const SizedBox(height: 4),
        const Divider(),
        Expanded(
          child: notesAsync.when(
            data: (notes) {
              final visible = quickQuery.isEmpty
                  ? notes
                  : notes
                      .where(
                        (n) =>
                            n.title.toLowerCase().contains(quickQuery) ||
                            n.previewText.toLowerCase().contains(quickQuery) ||
                            n.tags.any(
                              (t) => t.name.toLowerCase().contains(quickQuery),
                            ),
                      )
                      .toList();

              if (visible.isEmpty) {
                final hasFilter =
                    quickQuery.isNotEmpty || selectedTagId != null;
                return EmptyState(
                  icon: LucideIcons.fileText,
                  title: hasFilter
                      ? 'Nenhuma nota corresponde ao filtro'
                      : 'Nenhuma nota por aqui',
                  subtitle: hasFilter
                      ? 'Limpe o filtro de texto ou tag para ver todas as notas.'
                      : 'Crie sua primeira nota para começar a estudar.',
                  actionLabel:
                      !hasFilter && onCreateNote != null ? 'Nova nota' : null,
                  onAction: onCreateNote,
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.all(10),
                itemCount: visible.length,
                separatorBuilder: (context, index) => const SizedBox(height: 6),
                itemBuilder: (ctx, i) {
                  final note = visible[i];
                  final card = _NoteTile(
                    note: note,
                    selected: note.id == selectedNoteId,
                    showSubjectBadge: subjectId == null,
                    onTap: () => onNoteTap(note),
                    onAction: (a) => _handleNoteAction(ctx, ref, a, note),
                  );
                  if (!enableDragToMove) return card;
                  return Draggable<String>(
                    data: note.id,
                    feedback: Material(
                      elevation: 6,
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(width: 240, child: card),
                    ),
                    childWhenDragging: Opacity(opacity: 0.4, child: card),
                    child: card,
                  );
                },
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => EmptyState(
              icon: LucideIcons.triangleAlert,
              title: 'Erro ao carregar notas',
              subtitle: '$err',
              actionLabel: onRetry != null ? 'Tentar novamente' : null,
              onAction: onRetry,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _handleNoteAction(
    BuildContext context,
    WidgetRef ref,
    String action,
    NoteEntity note,
  ) async {
    final repo = ref.read(noteRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      switch (action) {
        case 'rename':
          final title = await _showRenameDialog(context, note.title);
          if (title != null) await repo.renameNote(note.id, title);
        case 'pin':
          await repo.togglePinNote(note.id, isPinned: !note.isPinned);
        case 'tags':
          await showTagPickerDialog(
            context,
            noteId: note.id,
            initialSelectedIds: note.tags.map((t) => t.id).toSet(),
          );
        case 'move':
          final target = await _showMoveDialog(context, ref, note);
          if (target != null && target.id != note.subjectId) {
            await repo.moveNote(noteId: note.id, targetSubjectId: target.id);
            if (!context.mounted) return;
            messenger.showSnackBar(
              SnackBar(content: Text('Nota movida para "${target.name}".')),
            );
          }
        case 'duplicate':
          final copyId = await repo.duplicateNote(note.id);
          ref.read(selectedNoteIdProvider.notifier).state = copyId;
          if (!context.mounted) return;
          messenger.showSnackBar(
            const SnackBar(content: Text('Nota duplicada.')),
          );
        case 'delete':
          await repo.moveToTrash(note.id);
          if (ref.read(selectedNoteIdProvider) == note.id) {
            ref.read(selectedNoteIdProvider.notifier).state = null;
          }
          if (!context.mounted) return;
          messenger.showSnackBar(
            SnackBar(
              content: Text('Nota "${note.title}" movida para a lixeira.'),
              action: SnackBarAction(
                label: 'Desfazer',
                onPressed: () async {
                  try {
                    await repo.restoreFromTrash(note.id);
                  } catch (e) {
                    if (context.mounted) {
                      messenger.showSnackBar(
                        SnackBar(content: Text('Erro ao restaurar nota: $e')),
                      );
                    }
                  }
                },
              ),
            ),
          );
      }
    } catch (e) {
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Não foi possível concluir a ação: $e')),
      );
    }
  }

  Future<String?> _showRenameDialog(BuildContext context, String current) {
    final ctrl = TextEditingController(text: current);
    String? errorText;
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Renomear nota'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            onSubmitted: (v) {
              if (v.trim().isEmpty) {
                setLocal(() => errorText = 'Informe um título para a nota.');
              } else {
                Navigator.of(ctx).pop(v.trim());
              }
            },
            decoration: InputDecoration(
              hintText: 'Título da nota',
              errorText: errorText,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (ctrl.text.trim().isEmpty) {
                  setLocal(() => errorText = 'Informe um título para a nota.');
                } else {
                  Navigator.of(ctx).pop(ctrl.text.trim());
                }
              },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<({String id, String name})?> _showMoveDialog(
    BuildContext context,
    WidgetRef ref,
    NoteEntity note,
  ) async {
    final subjects = await ref.read(allSubjectsProvider.future);
    if (!context.mounted) return null;
    if (subjects.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Crie outra matéria para mover esta nota.'),
        ),
      );
      return null;
    }
    return showDialog<({String id, String name})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mover para matéria'),
        content: SizedBox(
          width: 340,
          child: ListView(
            shrinkWrap: true,
            children: subjects.map((s) {
              return ListTile(
                leading: Icon(
                  SubjectPalette.iconFor(s.iconKey),
                  color: SubjectPalette.parseHex(s.colorHex),
                ),
                title: Text(s.name),
                subtitle: s.isArchived ? const Text('Arquivada') : null,
                trailing: s.id == note.subjectId
                    ? const Icon(Icons.check, size: 18)
                    : null,
                onTap: () => Navigator.of(ctx).pop((id: s.id, name: s.name)),
              );
            }).toList(),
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
}

class _NoteTile extends StatelessWidget {
  const _NoteTile({
    required this.note,
    required this.selected,
    required this.showSubjectBadge,
    required this.onTap,
    required this.onAction,
  });

  final NoteEntity note;
  final bool selected;
  final bool showSubjectBadge;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subjectColor = SubjectPalette.parseHex(note.subjectColorHex);
    final dateStr =
        DateFormat('dd/MM HH:mm', 'pt_BR').format(note.updatedAt.toLocal());

    return Card(
      color: selected
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
          : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (note.isPinned) ...[
                    Icon(
                      LucideIcons.pin,
                      size: 13,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      note.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    onSelected: onAction,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'rename',
                        child: Text('Renomear'),
                      ),
                      PopupMenuItem(
                        value: 'pin',
                        child: Text(note.isPinned ? 'Desafixar' : 'Fixar'),
                      ),
                      const PopupMenuItem(
                        value: 'tags',
                        child: Text('Gerenciar tags'),
                      ),
                      const PopupMenuItem(
                        value: 'move',
                        child: Text('Mover para matéria'),
                      ),
                      const PopupMenuItem(
                        value: 'duplicate',
                        child: Text('Duplicar'),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Mover para lixeira'),
                      ),
                    ],
                  ),
                ],
              ),
              if (note.previewText.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  note.previewText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (showSubjectBadge)
                    _Badge(
                      label: note.subjectName,
                      color: subjectColor,
                      bold: true,
                    ),
                  ...note.tags.take(3).map(
                        (t) => _Badge(
                          label: '#${t.name}',
                          color: SubjectPalette.parseHex(t.colorHex),
                        ),
                      ),
                  if (note.tags.length > 3)
                    Text(
                      '+${note.tags.length - 3}',
                      style: theme.textTheme.labelSmall,
                    ),
                  if (note.hasMedia)
                    Icon(
                      LucideIcons.image,
                      size: 13,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  if (note.hasDrawings)
                    Icon(
                      LucideIcons.penTool,
                      size: 13,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  Text(
                    dateStr,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color, this.bold = false});

  final String label;
  final Color color;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
            ),
      ),
    );
  }
}
