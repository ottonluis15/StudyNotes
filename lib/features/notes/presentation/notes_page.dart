import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../core/widgets/empty_state.dart';
import '../../subjects/presentation/subjects_providers.dart';
import 'notes_providers.dart';
import 'subject_notes_hub.dart';

/// Central visual de notas dentro de uma matéria específica (layout mobile).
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

    return Scaffold(
      body: SafeArea(
        child: subjectAsync.when(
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
                  ref.read(workspaceSectionProvider.notifier).state =
                      WorkspaceSection.home;
                  if (!inWorkspace && context.canPop()) context.pop();
                },
              );
            }

            return SubjectNotesHub(
              subject: loadedSubject,
              notesAsync: notesAsync,
              onBackToHome: () {
                ref.read(selectedSubjectIdProvider.notifier).state = null;
                ref.read(selectedNoteIdProvider.notifier).state = null;
                ref.read(workspaceSectionProvider.notifier).state =
                    WorkspaceSection.home;
                if (!inWorkspace && context.canPop()) context.pop();
              },
              onOpenSearch: () => context.push('/search'),
              onRetry: () => ref.invalidate(notesBySubjectProvider(subjectId)),
              onOpenNote: (note) {
                ref.read(selectedNoteIdProvider.notifier).state = note.id;
                if (!inWorkspace) context.push('/notes/${note.id}');
              },
              onCreateNote: () => _createAndOpenNote(context, ref),
              onCreateNoteInFolder: (folderId) =>
                  _createAndOpenNote(context, ref, folderId: folderId),
            );
          },
        ),
      ),
    );
  }

  Future<void> _createAndOpenNote(
    BuildContext context,
    WidgetRef ref, {
    String? folderId,
  }) async {
    try {
      final noteId = await ref
          .read(noteRepositoryProvider)
          .createNote(subjectId: subjectId, folderId: folderId);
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
