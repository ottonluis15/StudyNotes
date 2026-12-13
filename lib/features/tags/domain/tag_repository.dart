import 'tag_entity.dart';

/// Contrato de domínio para operações de tags globais e vínculo com notas.
abstract class TagRepository {
  Stream<List<TagEntity>> watchAllTags();

  Stream<List<TagEntity>> watchTagsForSubject(String subjectId);

  Future<TagEntity> createTag({
    required String name,
    required String colorHex,
  });

  Future<void> updateTag({
    required String id,
    required String name,
    required String colorHex,
  });

  Future<void> deleteTag(String id);

  Future<void> setNoteTags({
    required String noteId,
    required Set<String> tagIds,
  });
}
