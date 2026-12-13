import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';
import '../domain/subject_entity.dart';

final activeSubjectsProvider = StreamProvider<List<SubjectEntity>>((ref) {
  return ref
      .watch(subjectRepositoryProvider)
      .watchSubjects(archived: false);
});

final archivedSubjectsProvider = StreamProvider<List<SubjectEntity>>((ref) {
  return ref
      .watch(subjectRepositoryProvider)
      .watchSubjects(archived: true);
});

final allSubjectsProvider = StreamProvider<List<SubjectEntity>>((ref) {
  return ref.watch(subjectRepositoryProvider).watchAllSubjects();
});

final subjectByIdProvider = StreamProvider.family<SubjectEntity?, String>((
  ref,
  id,
) {
  return ref.watch(subjectRepositoryProvider).watchSubjectById(id);
});

final trashedSubjectsProvider = StreamProvider<List<SubjectEntity>>((ref) {
  return ref.watch(subjectRepositoryProvider).watchTrashedSubjects();
});
