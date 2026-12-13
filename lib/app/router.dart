import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/editor/presentation/note_editor_pane.dart';
import '../features/notes/presentation/notes_page.dart';
import '../features/search/presentation/search_and_tags_page.dart';
import '../features/settings/presentation/settings_page.dart';
import '../features/trash/presentation/trash_page.dart';
import '../features/tutorial/presentation/tutorial_page.dart';
import 'shell/adaptive_workspace_shell.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const AdaptiveWorkspaceShell(),
      ),
      GoRoute(
        path: '/subjects/:subjectId',
        builder: (context, state) => NotesPage(
          subjectId: state.pathParameters['subjectId']!,
        ),
      ),
      GoRoute(
        path: '/notes/:noteId',
        builder: (context, state) => NoteEditorPage(
          noteId: state.pathParameters['noteId']!,
        ),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) => const SearchAndTagsPage(),
      ),
      GoRoute(
        path: '/trash',
        builder: (context, state) => const TrashPage(),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsPage(),
      ),
      GoRoute(
        path: '/tutorial',
        builder: (context, state) => const TutorialPage(),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
