import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/widgets/empty_state.dart';
import '../../subjects/presentation/subjects_providers.dart';
import 'note_list_pane.dart';
import 'notes_providers.dart';

/// Tela de lista de notas dentro de uma matéria específica (layout mobile).
class NotesPage extends ConsumerWidget {
  const NotesPage({
    super.key,
    required this.subjectId,
    this.inWorkspace = false,
  });

  final bool inWorkspace;
  final String subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subjectAsync = ref.watch(subjectByIdProvider(subjectId));
    final notesAsync = ref.watch(notesBySubjectProvider(subjectId));
    final subject = subjectAsync.valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            if (subject != null) ...[
              Icon(
                SubjectPalette.iconFor(subject.iconKey),
                color: SubjectPalette.parseHex(subject.colorHex),
                size: 20,
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                subject?.name ?? 'Notas',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Busca global',
            icon: const Icon(LucideIcons.search),
            onPressed: () => context.push('/search'),
          ),
        ],
      ),
      body: subjectAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => EmptyState(
          icon: LucideIcons.triangleAlert,
          title: 'Erro ao carregar matéria',
          subtitle: '$err',
          actionLabel: 'Tentar novamente',
          onAction: () => ref.invalidate(subjectByIdProvider(subjectId)),
        ),
        data: (loadedSubject) {
          if (loadedSubject == null) {
            return EmptyState(
              icon: LucideIcons.folderX,
              title: 'Matéria indisponível',
              subtitle:
                  'Esta matéria foi removida ou movida para a lixeira.',
              actionLabel: 'Voltar para matérias',
              onAction: () {
                ref.read(selectedSubjectIdProvider.notifier).state = null;
                ref.read(selectedNoteIdProvider.notifier).state = null;
                if (!inWorkspace && context.canPop()) context.pop();
              },
            );
          }

          return NoteListPane(
            notesAsync: notesAsync,
            headerTitle:
                '${loadedSubject.noteCount} ${loadedSubject.noteCount == 1 ? 'nota' : 'notas'}',
            subjectId: subjectId,
            onRetry: () => ref.invalidate(notesBySubjectProvider(subjectId)),
            onNoteTap: (note) {
              ref.read(selectedNoteIdProvider.notifier).state = note.id;
              if (!inWorkspace) context.push('/notes/${note.id}');
            },
            onCreateNote: () => _createAndOpenNote(context, ref),
          );
        },
      ),
      floatingActionButton: subject == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _createAndOpenNote(context, ref),
              icon: const Icon(LucideIcons.plus),
              label: const Text('Nova nota'),
            ),
    );
  }

  Future<void> _createAndOpenNote(BuildContext context, WidgetRef ref) async {
    try {
      final noteId = await ref
          .read(noteRepositoryProvider)
          .createNote(subjectId: subjectId);
      if (!context.mounted) return;
      ref.read(selectedNoteIdProvider.notifier).state = noteId;
      if (!inWorkspace) await context.push('/notes/$noteId');
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível criar a nota: $e')),
      );
    }
  }
}
