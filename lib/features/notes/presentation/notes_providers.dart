import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';
import '../../../data/local/daos/note_dao.dart';
import '../domain/folder_entity.dart';
import '../domain/note_entity.dart';

final noteSortOrderProvider = StateProvider<NoteSortOrder>(
  (ref) => NoteSortOrder.updatedDesc,
);

final noteListTagFilterProvider = StateProvider<String?>((ref) => null);
final noteListQuickQueryProvider = StateProvider<String>((ref) => '');

/// Observa notas conforme a seção ativa e filtros da lista.
final filteredNotesProvider = StreamProvider<List<NoteEntity>>((ref) {
  final repo = ref.watch(noteRepositoryProvider);
  final section = ref.watch(workspaceSectionProvider);
  final subjectId = ref.watch(selectedSubjectIdProvider);
  final tagId = ref.watch(noteListTagFilterProvider);
  final sortOrder = ref.watch(noteSortOrderProvider);

  return repo.watchNotes(
    subjectId: section == WorkspaceSection.subject ? subjectId : null,
    tagId: tagId,
    onlyPinned: section == WorkspaceSection.pinned,
    includeArchivedSubjects: section == WorkspaceSection.subject,
    sortOrder: sortOrder,
  );
});

final notesBySubjectProvider = StreamProvider.family<List<NoteEntity>, String>((
  ref,
  subjectId,
) {
  final repo = ref.watch(noteRepositoryProvider);
  final tagId = ref.watch(noteListTagFilterProvider);
  final sortOrder = ref.watch(noteSortOrderProvider);
  return repo.watchNotes(
    subjectId: subjectId,
    tagId: tagId,
    includeArchivedSubjects: true,
    sortOrder: sortOrder,
  );
});

final noteByIdProvider = StreamProvider.family<NoteEntity?, String>((
  ref,
  noteId,
) {
  return ref.watch(noteRepositoryProvider).watchNoteById(noteId);
});

final trashedNotesProvider = StreamProvider<List<NoteEntity>>((ref) {
  return ref.watch(noteRepositoryProvider).watchTrashedNotes();
});

final trashCountProvider = StreamProvider<int>((ref) {
  return ref.watch(noteRepositoryProvider).watchTrashCount();
});

final foldersBySubjectProvider =
    StreamProvider.family<List<FolderEntity>, String>((ref, subjectId) {
  return ref.watch(noteRepositoryProvider).watchFolders(subjectId);
});

/// Solicita que o `NoteEditorPane` abra uma nota já posicionada em uma folha
/// específica (ex.: ao escolher uma folha na galeria da Central da Matéria).
final requestedNotePageIndexProvider =
    StateProvider<({String noteId, int pageIndex})?>((ref) => null);
