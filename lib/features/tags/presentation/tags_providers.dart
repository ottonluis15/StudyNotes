import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';
import '../domain/tag_entity.dart';

final allTagsProvider = StreamProvider<List<TagEntity>>((ref) {
  return ref.watch(tagRepositoryProvider).watchAllTags();
});

final subjectTagsProvider = StreamProvider.family<List<TagEntity>, String>((
  ref,
  subjectId,
) {
  return ref.watch(tagRepositoryProvider).watchTagsForSubject(subjectId);
});
