import '../../../data/local/daos/note_dao.dart';
import 'folder_entity.dart';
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
    String? folderId,
    String title = 'Sem título',
  });

  Stream<List<FolderEntity>> watchFolders(String subjectId);
  Future<String> createFolder({
    required String subjectId,
    required String name,
    String? colorHex,
  });
  Future<void> updateFolder({
    required String folderId,
    required String name,
    String? colorHex,
  });
  Future<void> moveNoteToFolder({
    required String noteId,
    required String? folderId,
  });
  Future<void> deleteFolder(String folderId, {required bool deleteNotes});

  Future<void> renameNote(String noteId, String title);
  Future<void> moveNote({required String noteId, required String targetSubjectId});
  Future<void> togglePinNote(String noteId, {required bool isPinned});
  Future<String> duplicateNote(String sourceNoteId);
  Future<void> moveToTrash(String noteId);
  Future<void> restoreFromTrash(String noteId);
  Future<void> permanentlyDelete(String noteId);
  Future<void> emptyTrash();
}
