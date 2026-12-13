import '../../features/search/domain/search_repository.dart';
import '../../features/search/domain/search_result.dart';
import '../local/daos/tag_and_search_dao.dart';

/// Implementação local de [SearchRepository] apoiada no índice SQLite FTS5.
class LocalSearchRepository implements SearchRepository {
  LocalSearchRepository(this._dao);

  final TagAndSearchDao _dao;

  @override
  Future<List<SearchResult>> searchNotes({
    required String query,
    String? subjectId,
    Set<String> tagIds = const {},
    bool includeArchived = false,
  }) =>
      _dao.searchNotes(
        query: query,
        subjectId: subjectId,
        tagIds: tagIds,
        includeArchived: includeArchived,
      );
}
