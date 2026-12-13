import 'search_result.dart';

/// Contrato de domínio para busca global em título, conteúdo e tags.
abstract class SearchRepository {
  Future<List<SearchResult>> searchNotes({
    required String query,
    String? subjectId,
    Set<String> tagIds = const {},
    bool includeArchived = false,
  });
}
