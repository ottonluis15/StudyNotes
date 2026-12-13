import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/widgets/empty_state.dart';
import '../../notes/domain/note_entity.dart';
import '../../notes/presentation/notes_providers.dart';
import '../../subjects/domain/subject_entity.dart';
import '../../subjects/presentation/subjects_providers.dart';

enum _TrashTab { notes, subjects }

/// Painel reutilizável da Lixeira (usado no desktop/tablet e na tela mobile).
/// Permite restaurar notas/matérias, excluir definitivamente ou esvaziar tudo.
class TrashPane extends ConsumerStatefulWidget {
  const TrashPane({super.key, this.leading});

  final Widget? leading;

  @override
  ConsumerState<TrashPane> createState() => _TrashPaneState();
}

class _TrashPaneState extends ConsumerState<TrashPane> {
  _TrashTab _tab = _TrashTab.notes;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notesAsync = ref.watch(trashedNotesProvider);
    final subjectsAsync = ref.watch(trashedSubjectsProvider);
    final hasAnyItems = (notesAsync.valueOrNull?.isNotEmpty ?? false) ||
        (subjectsAsync.valueOrNull?.isNotEmpty ?? false);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              if (widget.leading != null) ...[
                widget.leading!,
                const SizedBox(width: 4),
              ],
              Icon(LucideIcons.trash2, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Lixeira',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (hasAnyItems)
                TextButton.icon(
                  onPressed: _busy ? null : _confirmEmptyTrash,
                  icon: const Icon(LucideIcons.trash2, size: 16),
                  label: const Text('Esvaziar'),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: SegmentedButton<_TrashTab>(
            segments: [
              ButtonSegment(
                value: _TrashTab.notes,
                label: Text('Notas (${notesAsync.valueOrNull?.length ?? 0})'),
                icon: const Icon(LucideIcons.fileText, size: 15),
              ),
              ButtonSegment(
                value: _TrashTab.subjects,
                label: Text(
                  'Matérias (${subjectsAsync.valueOrNull?.length ?? 0})',
                ),
                icon: const Icon(LucideIcons.folder, size: 15),
              ),
            ],
            selected: {_tab},
            onSelectionChanged: (v) => setState(() => _tab = v.first),
          ),
        ),
        const Divider(),
        Expanded(
          child: _tab == _TrashTab.notes
              ? _buildNotesList(notesAsync)
              : _buildSubjectsList(subjectsAsync),
        ),
      ],
    );
  }

  Widget _buildNotesList(AsyncValue<List<NoteEntity>> notesAsync) {
    return notesAsync.when(
      data: (notes) {
        if (notes.isEmpty) {
          return const EmptyState(
            icon: LucideIcons.trash2,
            title: 'Nenhuma nota na lixeira',
            subtitle: 'Notas excluídas aparecem aqui para restauração ou remoção definitiva.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(14),
          itemCount: notes.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, i) => _TrashedNoteCard(
            note: notes[i],
            busy: _busy,
            onRestore: () => _restoreNote(notes[i]),
            onPermanentDelete: () => _permanentlyDeleteNote(notes[i]),
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => EmptyState(
        icon: LucideIcons.triangleAlert,
        title: 'Erro ao carregar notas da lixeira',
        subtitle: '$err',
        actionLabel: 'Tentar novamente',
        onAction: () => ref.invalidate(trashedNotesProvider),
      ),
    );
  }

  Widget _buildSubjectsList(AsyncValue<List<SubjectEntity>> subjectsAsync) {
    return subjectsAsync.when(
      data: (subjects) {
        if (subjects.isEmpty) {
          return const EmptyState(
            icon: LucideIcons.folderX,
            title: 'Nenhuma matéria na lixeira',
            subtitle: 'Ao restaurar uma matéria, as notas excluídas junto com ela voltam automaticamente.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.all(14),
          itemCount: subjects.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, i) => _TrashedSubjectCard(
            subject: subjects[i],
            busy: _busy,
            onRestore: () => _restoreSubject(subjects[i]),
            onPermanentDelete: () => _permanentlyDeleteSubject(subjects[i]),
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => EmptyState(
        icon: LucideIcons.triangleAlert,
        title: 'Erro ao carregar matérias da lixeira',
        subtitle: '$err',
        actionLabel: 'Tentar novamente',
        onAction: () => ref.invalidate(trashedSubjectsProvider),
      ),
    );
  }

  Future<void> _runAction(Future<void> Function() action, String successMsg) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(successMsg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Operação falhou: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreNote(NoteEntity note) => _runAction(
    () => ref.read(noteRepositoryProvider).restoreFromTrash(note.id),
    note.subjectDeleted
        ? 'Nota "${note.title}" e matéria "${note.subjectName}" restauradas.'
        : 'Nota "${note.title}" restaurada.',
  );

  Future<void> _restoreSubject(SubjectEntity subject) => _runAction(
    () => ref.read(subjectRepositoryProvider).restoreFromTrash(subject.id),
    'Matéria "${subject.name}" restaurada.',
  );

  Future<void> _permanentlyDeleteNote(NoteEntity note) async {
    final ok = await _confirmPermanent(
      title: 'Excluir nota definitivamente?',
      message: 'A nota "${note.title}" será removida para sempre e não poderá ser recuperada.',
    );
    if (!ok) return;
    await _runAction(
      () => ref.read(noteRepositoryProvider).permanentlyDelete(note.id),
      'Nota excluída definitivamente.',
    );
  }

  Future<void> _permanentlyDeleteSubject(SubjectEntity subject) async {
    final ok = await _confirmPermanent(
      title: 'Excluir matéria definitivamente?',
      message:
          'A matéria "${subject.name}" e todas as notas associadas na lixeira serão apagadas permanentemente.',
    );
    if (!ok) return;
    await _runAction(
      () => ref.read(subjectRepositoryProvider).permanentlyDelete(subject.id),
      'Matéria excluída definitivamente.',
    );
  }

  Future<void> _confirmEmptyTrash() async {
    final ok = await _confirmPermanent(
      title: 'Esvaziar lixeira?',
      message: 'Todos os itens da lixeira serão excluídos permanentemente. Esta ação não pode ser desfeita.',
      confirmLabel: 'Esvaziar lixeira',
    );
    if (!ok) return;
    await _runAction(
      () => ref.read(noteRepositoryProvider).emptyTrash(),
      'Lixeira esvaziada.',
    );
  }

  Future<bool> _confirmPermanent({
    required String title,
    required String message,
    String confirmLabel = 'Excluir definitivamente',
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

class _TrashedNoteCard extends StatelessWidget {
  const _TrashedNoteCard({
    required this.note,
    required this.busy,
    required this.onRestore,
    required this.onPermanentDelete,
  });

  final NoteEntity note;
  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onPermanentDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subjectColor = SubjectPalette.parseHex(note.subjectColorHex);
    final deletedStr = note.deletedAt == null
        ? ''
        : DateFormat('dd/MM HH:mm', 'pt_BR').format(note.deletedAt!.toLocal());

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    note.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (deletedStr.isNotEmpty)
                  Text(
                    deletedStr,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            if (note.previewText.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                note.previewText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: subjectColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    note.subjectDeleted
                        ? '${note.subjectName} (na lixeira)'
                        : note.subjectName,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: subjectColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: busy ? null : onRestore,
                  icon: const Icon(LucideIcons.rotateCcw, size: 15),
                  label: const Text('Restaurar'),
                ),
                TextButton.icon(
                  onPressed: busy ? null : onPermanentDelete,
                  icon: const Icon(LucideIcons.trash2, size: 15),
                  label: const Text('Apagar'),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TrashedSubjectCard extends StatelessWidget {
  const _TrashedSubjectCard({
    required this.subject,
    required this.busy,
    required this.onRestore,
    required this.onPermanentDelete,
  });

  final SubjectEntity subject;
  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onPermanentDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = SubjectPalette.parseHex(subject.colorHex);
    final deletedStr = subject.deletedAt == null
        ? ''
        : DateFormat('dd/MM HH:mm', 'pt_BR').format(subject.deletedAt!.toLocal());

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: color.withValues(alpha: 0.15),
                  child: Icon(
                    SubjectPalette.iconFor(subject.iconKey),
                    color: color,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        subject.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${subject.noteCount} ${subject.noteCount == 1 ? 'nota no lote' : 'notas no lote'}'
                        '${deletedStr.isEmpty ? '' : ' · $deletedStr'}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  onPressed: busy ? null : onRestore,
                  icon: const Icon(LucideIcons.rotateCcw, size: 15),
                  label: const Text('Restaurar matéria'),
                ),
                TextButton.icon(
                  onPressed: busy ? null : onPermanentDelete,
                  icon: const Icon(LucideIcons.trash2, size: 15),
                  label: const Text('Apagar definitivamente'),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
