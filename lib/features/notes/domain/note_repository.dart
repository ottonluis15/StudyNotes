import '../../../data/local/daos/note_dao.dart';
import 'note_entity.dart';

/// Contrato de acesso às notas (listagem, organização e lixeira).
abstract interface class NoteRepository {
  Stream<List<NoteEntity>> watchNotes({
    String? subjectId,
    String? tagId,
    bool onlyPinned = false,
    bool includeArchivedSubjects = false,
    NoteSortOrder sortOrder = NoteSortOrder.updatedDesc,
  });

  Stream<NoteEntity?> watchNoteById(String noteId);
  Stream<List<NoteEntity>> watchTrashedNotes();
  Stream<int> watchTrashCount();

  Future<String> createNote({
    required String subjectId,
    String title = 'Sem título',
  });

  Future<void> renameNote(String noteId, String title);
  Future<void> moveNote({required String noteId, required String targetSubjectId});
  Future<void> togglePinNote(String noteId, {required bool isPinned});
  Future<String> duplicateNote(String sourceNoteId);
  Future<void> moveToTrash(String noteId);
  Future<void> restoreFromTrash(String noteId);
  Future<void> permanentlyDelete(String noteId);
  Future<void> emptyTrash();
}
