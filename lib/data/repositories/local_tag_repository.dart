import '../../features/tags/domain/tag_entity.dart';
import '../../features/tags/domain/tag_repository.dart';
import '../local/daos/tag_and_search_dao.dart';

/// Implementação local de [TagRepository] apoiada no SQLite/Drift.
class LocalTagRepository implements TagRepository {
  LocalTagRepository(this._dao);

  final TagAndSearchDao _dao;

  @override
  Stream<List<TagEntity>> watchAllTags() => _dao.watchAllTags();

  @override
  Stream<List<TagEntity>> watchTagsForSubject(String subjectId) =>
      _dao.watchTagsForSubject(subjectId);

  @override
  Future<TagEntity> createTag({
    required String name,
    required String colorHex,
  }) =>
      _dao.createTag(name: name, colorHex: colorHex);

  @override
  Future<void> updateTag({
    required String id,
    required String name,
    required String colorHex,
  }) =>
      _dao.updateTag(id: id, name: name, colorHex: colorHex);

  @override
  Future<void> deleteTag(String id) => _dao.deleteTag(id);

  @override
  Future<void> setNoteTags({
    required String noteId,
    required Set<String> tagIds,
  }) =>
      _dao.setNoteTags(noteId: noteId, tagIds: tagIds);
}
