import '../../features/notes/domain/folder_entity.dart';
import '../../features/notes/domain/note_entity.dart';
import '../../features/notes/domain/note_repository.dart';
import '../local/daos/note_dao.dart';

/// Implementação local (SQLite/Drift) do contrato [NoteRepository].
class LocalNoteRepository implements NoteRepository {
  LocalNoteRepository(this._dao);

  final NoteDao _dao;

  @override
  Stream<List<NoteEntity>> watchNotes({
    String? subjectId,
    String? tagId,
    bool onlyPinned = false,
    bool includeArchivedSubjects = false,
    NoteSortOrder sortOrder = NoteSortOrder.updatedDesc,
  }) =>
      _dao.watchNotes(
        subjectId: subjectId,
        tagId: tagId,
        onlyPinned: onlyPinned,
        includeArchivedSubjects: includeArchivedSubjects,
        sortOrder: sortOrder,
      );

  @override
  Stream<NoteEntity?> watchNoteById(String noteId) =>
      _dao.watchNoteById(noteId);

  @override
  Stream<List<NoteEntity>> watchTrashedNotes() => _dao.watchTrashedNotes();

  @override
  Stream<int> watchTrashCount() => _dao.watchTrashCount();

  @override
  Future<String> createNote({
    required String subjectId,
    String? folderId,
    String title = 'Sem título',
  }) =>
      _dao.createNote(subjectId: subjectId, folderId: folderId, title: title);

  @override
  Stream<List<FolderEntity>> watchFolders(String subjectId) =>
      _dao.watchFolders(subjectId);

  @override
  Future<String> createFolder({
    required String subjectId,
    required String name,
    String? colorHex,
  }) =>
      _dao.createFolder(
        subjectId: subjectId,
        name: name,
        colorHex: colorHex,
      );

  @override
  Future<void> updateFolder({
    required String folderId,
    required String name,
    String? colorHex,
  }) =>
      _dao.updateFolder(folderId: folderId, name: name, colorHex: colorHex);

  @override
  Future<void> moveNoteToFolder({
    required String noteId,
    required String? folderId,
  }) =>
      _dao.moveNoteToFolder(noteId: noteId, folderId: folderId);

  @override
  Future<void> deleteFolder(String folderId, {required bool deleteNotes}) =>
      _dao.deleteFolder(folderId, deleteNotes: deleteNotes);

  @override
  Future<void> renameNote(String noteId, String title) =>
      _dao.updateNoteTitle(noteId, title);

  @override
  Future<void> moveNote({
    required String noteId,
    required String targetSubjectId,
  }) =>
      _dao.moveNote(noteId: noteId, targetSubjectId: targetSubjectId);

  @override
  Future<void> togglePinNote(String noteId, {required bool isPinned}) =>
      _dao.togglePinNote(noteId, isPinned: isPinned);

  @override
  Future<String> duplicateNote(String sourceNoteId) =>
      _dao.duplicateNote(sourceNoteId);

  @override
  Future<void> moveToTrash(String noteId) => _dao.deleteNote(noteId);

  @override
  Future<void> restoreFromTrash(String noteId) => _dao.restoreNote(noteId);

  @override
  Future<void> permanentlyDelete(String noteId) =>
      _dao.permanentlyDeleteNote(noteId);

  @override
  Future<void> emptyTrash() => _dao.emptyTrash();
}
