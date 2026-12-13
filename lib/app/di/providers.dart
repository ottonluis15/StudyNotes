import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/database.dart';
import '../../data/repositories/local_note_repository.dart';
import '../../data/repositories/local_search_repository.dart';
import '../../data/repositories/local_subject_repository.dart';
import '../../data/repositories/local_tag_repository.dart';
import '../../features/notes/domain/note_repository.dart';
import '../../features/search/domain/search_repository.dart';
import '../../features/subjects/domain/subject_repository.dart';
import '../../features/tags/domain/tag_repository.dart';

/// Instância única do banco local SQLite (Drift), encerrada ao destruir o escopo.
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final subjectRepositoryProvider = Provider<SubjectRepository>((ref) {
  return LocalSubjectRepository(ref.watch(databaseProvider).subjectDao);
});

final noteRepositoryProvider = Provider<NoteRepository>((ref) {
  return LocalNoteRepository(ref.watch(databaseProvider).noteDao);
});

final tagRepositoryProvider = Provider<TagRepository>((ref) {
  return LocalTagRepository(ref.watch(databaseProvider).tagAndSearchDao);
});

final searchRepositoryProvider = Provider<SearchRepository>((ref) {
  return LocalSearchRepository(ref.watch(databaseProvider).tagAndSearchDao);
});

/// Grava edições pendentes dos editores montados antes de copiar ou restaurar dados.
final editorSaveCallbacksProvider =
    Provider((ref) => <Future<void> Function()>{});

/// Visão ativa na barra lateral desktop/tablet e na página inicial.
enum WorkspaceSection {
  home,
  allNotes,
  pinned,
  subject,
  archived,
  trash,
  tutorial,
}

final workspaceSectionProvider = StateProvider<WorkspaceSection>(
  (ref) => WorkspaceSection.home,
);

final selectedSubjectIdProvider = StateProvider<String?>((ref) => null);
final selectedNoteIdProvider = StateProvider<String?>((ref) => null);
final focusModeProvider = StateProvider<bool>((ref) => false);
