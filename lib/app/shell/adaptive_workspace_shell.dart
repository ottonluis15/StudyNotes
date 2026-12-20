import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/widgets/empty_state.dart';
import '../../features/editor/presentation/editor_shortcuts.dart';
import '../../features/editor/presentation/note_editor_pane.dart';
import '../../features/notes/presentation/note_list_pane.dart';
import '../../features/notes/presentation/notes_providers.dart';
import '../../features/notes/presentation/subject_notes_hub.dart';
import '../../features/search/domain/search_result.dart';
import '../../features/search/presentation/command_palette_dialog.dart';
import '../../features/subjects/presentation/subject_form_dialog.dart';
import '../../features/subjects/presentation/subjects_home_pane.dart';
import '../../features/subjects/presentation/subjects_providers.dart';
import '../../features/subjects/presentation/subjects_sidebar.dart';
import '../../features/trash/presentation/trash_pane.dart';
import '../../features/tutorial/presentation/tutorial_page.dart';
import '../di/providers.dart';
import 'compact_workspace.dart';

class _OpenSearchIntent extends Intent {
  const _OpenSearchIntent();
}

class _CreateNoteIntent extends Intent {
  const _CreateNoteIntent();
}

class _ToggleFocusIntent extends Intent {
  const _ToggleFocusIntent();
}

class _ShowShortcutsIntent extends Intent {
  const _ShowShortcutsIntent();
}

/// Shell adaptativo:
/// - Compacto (<600dp): [CompactWorkspace] com navegação empilhada.
/// - Médio (600–1024dp): Drawer de matérias + lista de notas + editor (ou lixeira).
/// - Expandido (>1024dp): 3 colunas fixas (Matérias | Notas | Editor) + atalhos.
class AdaptiveWorkspaceShell extends ConsumerWidget {
  const AdaptiveWorkspaceShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sizeClass = Breakpoints.of(context);
    if (sizeClass == ScreenSizeClass.compact) return const CompactWorkspace();

    final isExpanded = sizeClass == ScreenSizeClass.expanded;
    final section = ref.watch(workspaceSectionProvider);
    final isHome = section == WorkspaceSection.home;
    final isTutorial = section == WorkspaceSection.tutorial;
    final isTrash = section == WorkspaceSection.trash;
    final isSubjectHub = section == WorkspaceSection.subject;
    final selectedSubjectId = ref.watch(selectedSubjectIdProvider);
    final selectedNoteId = ref.watch(selectedNoteIdProvider);
    final focusMode = !isTrash &&
        !isHome &&
        !isTutorial &&
        ref.watch(focusModeProvider) &&
        selectedNoteId != null;
    final notesAsync = ref.watch(filteredNotesProvider);
    final activeSubjects =
        ref.watch(activeSubjectsProvider).valueOrNull ?? const [];
    final selectedSubject = selectedSubjectId == null
        ? null
        : ref.watch(subjectByIdProvider(selectedSubjectId)).valueOrNull;

    final headerTitle = switch (section) {
      WorkspaceSection.home => 'Início',
      WorkspaceSection.allNotes => 'Todas as notas',
      WorkspaceSection.pinned => 'Fixadas',
      WorkspaceSection.archived => 'Arquivadas',
      WorkspaceSection.trash => 'Lixeira',
      WorkspaceSection.tutorial => 'Tutorial',
      WorkspaceSection.subject => selectedSubject?.name ?? 'Notas',
    };

    void handleSearchSelection(SearchResult result) {
      ref.read(selectedSubjectIdProvider.notifier).state = result.subjectId;
      ref.read(workspaceSectionProvider.notifier).state =
          WorkspaceSection.subject;
      ref.read(selectedNoteIdProvider.notifier).state = result.noteId;
    }

    Future<void> createNote({String? folderId}) async {
      try {
        var targetId = selectedSubjectId;
        if (targetId == null) {
          if (activeSubjects.isNotEmpty) {
            targetId = activeSubjects.first.id;
          } else {
            final created = await showSubjectFormDialog(context);
            if (created == null) return;
            targetId = created.id;
          }
        }
        final noteId = await ref
            .read(noteRepositoryProvider)
            .createNote(subjectId: targetId, folderId: folderId);
        ref.read(selectedSubjectIdProvider.notifier).state = targetId;
        ref.read(workspaceSectionProvider.notifier).state =
            WorkspaceSection.subject;
        ref.read(selectedNoteIdProvider.notifier).state = noteId;
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível criar a nota: $e')),
        );
      }
    }

    void openPalette() {
      unawaited(
        showCommandPalette(
          context,
          ref,
          onSelectResult: handleSearchSelection,
        ),
      );
    }

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _OpenSearchIntent(),
        SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _OpenSearchIntent(),
        SingleActivator(LogicalKeyboardKey.keyN, control: true):
            _CreateNoteIntent(),
        SingleActivator(LogicalKeyboardKey.keyN, meta: true):
            _CreateNoteIntent(),
        SingleActivator(LogicalKeyboardKey.backslash, control: true):
            _ToggleFocusIntent(),
        SingleActivator(LogicalKeyboardKey.backslash, meta: true):
            _ToggleFocusIntent(),
        SingleActivator(LogicalKeyboardKey.semicolon, control: true):
            _ShowShortcutsIntent(),
        SingleActivator(LogicalKeyboardKey.semicolon, meta: true):
            _ShowShortcutsIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _OpenSearchIntent: CallbackAction<_OpenSearchIntent>(
            onInvoke: (_) {
              openPalette();
              return null;
            },
          ),
          _CreateNoteIntent: CallbackAction<_CreateNoteIntent>(
            onInvoke: (_) {
              unawaited(createNote());
              return null;
            },
          ),
          _ToggleFocusIntent: CallbackAction<_ToggleFocusIntent>(
            onInvoke: (_) {
              ref.read(focusModeProvider.notifier).state = !focusMode;
              return null;
            },
          ),
          _ShowShortcutsIntent: CallbackAction<_ShowShortcutsIntent>(
            onInvoke: (_) {
              unawaited(showEditorShortcutsDialog(context));
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            drawer: isExpanded
                ? null
                : Drawer(
                    width: 270,
                    child: SafeArea(
                      child: SubjectsSidebar(
                        onOpenSearch: () {
                          Navigator.of(context).pop();
                          openPalette();
                        },
                        onOpenSettings: () {
                          Navigator.of(context).pop();
                          unawaited(context.push('/settings'));
                        },
                        onSubjectSelected: () => Navigator.of(context).pop(),
                      ),
                    ),
                  ),
            body: SafeArea(
              child: Row(
                children: [
                  if (isExpanded && !focusMode)
                    SubjectsSidebar(
                      onOpenSearch: openPalette,
                      onOpenSettings: () => unawaited(context.push('/settings')),
                    ),
                  if (isHome)
                    Expanded(
                      child: Builder(
                        builder: (ctx) => SubjectsHomePane(
                          leading: isExpanded
                              ? null
                              : IconButton(
                                  tooltip: 'Menu',
                                  icon: const Icon(LucideIcons.menu, size: 19),
                                  onPressed: () =>
                                      Scaffold.of(ctx).openDrawer(),
                                ),
                          onOpenSearch: openPalette,
                          onOpenTutorial: () {
                            ref.read(workspaceSectionProvider.notifier).state =
                                WorkspaceSection.tutorial;
                            ref.read(selectedNoteIdProvider.notifier).state =
                                null;
                          },
                          onOpenSubject: (subject) {
                            ref.read(selectedSubjectIdProvider.notifier).state =
                                subject.id;
                            ref.read(workspaceSectionProvider.notifier).state =
                                WorkspaceSection.subject;
                            ref.read(selectedNoteIdProvider.notifier).state =
                                null;
                          },
                        ),
                      ),
                    )
                  else if (isTutorial)
                    Expanded(
                      child: Builder(
                        builder: (ctx) => TutorialPane(
                          leading: isExpanded
                              ? null
                              : IconButton(
                                  tooltip: 'Menu',
                                  icon: const Icon(LucideIcons.menu, size: 19),
                                  onPressed: () =>
                                      Scaffold.of(ctx).openDrawer(),
                                ),
                        ),
                      ),
                    )
                  else if (isTrash)
                    Expanded(
                      child: Builder(
                        builder: (ctx) => TrashPane(
                          leading: isExpanded
                              ? null
                              : IconButton(
                                  tooltip: 'Matérias',
                                  icon: const Icon(LucideIcons.menu, size: 18),
                                  onPressed: () =>
                                      Scaffold.of(ctx).openDrawer(),
                                ),
                        ),
                      ),
                    )
                  else if (isSubjectHub && selectedSubject != null)
                    Expanded(
                      child: selectedNoteId == null
                          ? Builder(
                              builder: (ctx) => SubjectNotesHub(
                                subject: selectedSubject,
                                notesAsync: notesAsync,
                                leading: isExpanded
                                    ? null
                                    : IconButton(
                                        tooltip: 'Menu',
                                        icon: const Icon(
                                          LucideIcons.menu,
                                          size: 19,
                                        ),
                                        onPressed: () =>
                                            Scaffold.of(ctx).openDrawer(),
                                      ),
                                onBackToHome: () {
                                  ref
                                      .read(workspaceSectionProvider.notifier)
                                      .state = WorkspaceSection.home;
                                  ref
                                      .read(selectedSubjectIdProvider.notifier)
                                      .state = null;
                                  ref
                                      .read(selectedNoteIdProvider.notifier)
                                      .state = null;
                                },
                                onOpenSearch: openPalette,
                                onRetry: () =>
                                    ref.invalidate(filteredNotesProvider),
                                onOpenNote: (n) => ref
                                    .read(selectedNoteIdProvider.notifier)
                                    .state = n.id,
                                onCreateNote: () => unawaited(createNote()),
                                onCreateNoteInFolder: (folderId) =>
                                    unawaited(createNote(folderId: folderId)),
                              ),
                            )
                          : NoteEditorPane(
                              key: ValueKey(selectedNoteId),
                              noteId: selectedNoteId,
                              showBackButton: true,
                              onBack: () => ref
                                  .read(selectedNoteIdProvider.notifier)
                                  .state = null,
                            ),
                    )
                  else ...[
                    if (!focusMode)
                      Container(
                        width: isExpanded ? 315 : 275,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surface,
                          border: Border(
                            right: BorderSide(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant
                                  .withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                        child: Column(
                          children: [
                            if (!isExpanded)
                              Builder(
                                builder: (ctx) => Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(8, 6, 8, 0),
                                  child: Row(
                                    children: [
                                      IconButton(
                                        tooltip: 'Matérias',
                                        icon: const Icon(
                                          LucideIcons.menu,
                                          size: 18,
                                        ),
                                        onPressed: () =>
                                            Scaffold.of(ctx).openDrawer(),
                                      ),
                                      const Spacer(),
                                      IconButton(
                                        tooltip: 'Busca rápida',
                                        icon: const Icon(
                                          LucideIcons.search,
                                          size: 18,
                                        ),
                                        onPressed: openPalette,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            Expanded(
                              child: NoteListPane(
                                notesAsync: notesAsync,
                                headerTitle: headerTitle,
                                subjectId: section == WorkspaceSection.subject
                                    ? selectedSubjectId
                                    : null,
                                selectedNoteId: selectedNoteId,
                                enableDragToMove: isExpanded,
                                onRetry: () =>
                                    ref.invalidate(filteredNotesProvider),
                                onNoteTap: (n) => ref
                                    .read(selectedNoteIdProvider.notifier)
                                    .state = n.id,
                                onCreateNote: () => unawaited(createNote()),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: selectedNoteId == null
                          ? EmptyState(
                              icon: LucideIcons.notebookPen,
                              title: 'Selecione ou crie uma nota',
                              subtitle:
                                  'Use Ctrl+N para criar uma nota ou Ctrl+K para buscar no caderno.',
                              actionLabel: 'Nova nota',
                              onAction: () => unawaited(createNote()),
                            )
                          : NoteEditorPane(
                              key: ValueKey(selectedNoteId),
                              noteId: selectedNoteId,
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
