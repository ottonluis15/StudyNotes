import 'subject_entity.dart';

/// Contrato de acesso às matérias (ativos, arquivados e lixeira).
abstract interface class SubjectRepository {
  Stream<List<SubjectEntity>> watchSubjects({bool archived = false});
  Stream<List<SubjectEntity>> watchAllSubjects();
  Stream<SubjectEntity?> watchSubjectById(String id);
  Stream<List<SubjectEntity>> watchTrashedSubjects();

  Future<SubjectEntity> createSubject({
    required String name,
    required String colorHex,
    required String iconKey,
  });

  Future<void> updateSubject({
    required String id,
    required String name,
    required String colorHex,
    required String iconKey,
  });

  Future<void> setArchived(String id, {required bool archived});
  Future<void> moveToTrash(String id);
  Future<void> restoreFromTrash(String id);
  Future<void> permanentlyDelete(String id);
}
