import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/editor/presentation/editor_shortcuts.dart';
import '../../features/editor/presentation/note_editor_pane.dart';
import '../../features/notes/presentation/notes_page.dart';
import '../../features/subjects/presentation/subjects_page.dart';
import '../di/providers.dart';

/// A pilha do celular deriva dos mesmos IDs que os painéis maiores.
/// Redimensionar não empilha rotas extras nem descarta a seleção.
class CompactWorkspace extends ConsumerStatefulWidget {
  const CompactWorkspace({super.key});

  @override
  ConsumerState<CompactWorkspace> createState() => _CompactWorkspaceState();
}

class _CompactWorkspaceState extends ConsumerState<CompactWorkspace> {
  final navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final subject = ref.watch(selectedSubjectIdProvider);
    final note = ref.watch(selectedNoteIdProvider);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.semicolon, control: true):
            () => unawaited(showEditorShortcutsDialog(context)),
        const SingleActivator(LogicalKeyboardKey.semicolon, meta: true): () =>
            unawaited(showEditorShortcutsDialog(context)),
      },
      child: NavigatorPopHandler<Object?>(
        onPopWithResult: (result) => navigator.currentState?.pop(result),
        child: Navigator(
          key: navigator,
          pages: [
            const MaterialPage<void>(
              key: ValueKey('subjects'),
              child: SubjectsPage(),
            ),
            if (subject != null)
              MaterialPage<void>(
                key: ValueKey('subject-$subject'),
                child: NotesPage(subjectId: subject, inWorkspace: true),
              ),
            if (note != null)
              MaterialPage<void>(
                key: ValueKey('note-$note'),
                child: NoteEditorPage(noteId: note),
              ),
          ],
          onDidRemovePage: (page) {
            if (!mounted) return;
            // Uma página substituída não deve limpar a nova seleção.
            final currentNote = ref.read(selectedNoteIdProvider);
            final currentSubject = ref.read(selectedSubjectIdProvider);
            if (page.key == ValueKey('note-$currentNote')) {
              ref.read(selectedNoteIdProvider.notifier).state = null;
            } else if (page.key == ValueKey('subject-$currentSubject')) {
              ref.read(selectedSubjectIdProvider.notifier).state = null;
              ref.read(workspaceSectionProvider.notifier).state =
                  WorkspaceSection.home;
            }
          },
        ),
      ),
    );
  }
}
