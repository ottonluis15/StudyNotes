import '../../features/subjects/domain/subject_entity.dart';
import '../../features/subjects/domain/subject_repository.dart';
import '../local/daos/subject_dao.dart';

/// Implementação local (SQLite/Drift) do contrato [SubjectRepository].
class LocalSubjectRepository implements SubjectRepository {
  LocalSubjectRepository(this._dao);

  final SubjectDao _dao;

  @override
  Stream<List<SubjectEntity>> watchSubjects({bool archived = false}) =>
      _dao.watchSubjects(archived: archived);

  @override
  Stream<List<SubjectEntity>> watchAllSubjects() => _dao.watchAllSubjects();

  @override
  Stream<SubjectEntity?> watchSubjectById(String id) =>
      _dao.watchSubjectById(id);

  @override
  Stream<List<SubjectEntity>> watchTrashedSubjects() =>
      _dao.watchTrashedSubjects();

  @override
  Future<SubjectEntity> createSubject({
    required String name,
    required String colorHex,
    required String iconKey,
  }) =>
      _dao.createSubject(name: name, colorHex: colorHex, iconKey: iconKey);

  @override
  Future<void> updateSubject({
    required String id,
    required String name,
    required String colorHex,
    required String iconKey,
  }) =>
      _dao.updateSubject(
        id: id,
        name: name,
        colorHex: colorHex,
        iconKey: iconKey,
      );

  @override
  Future<void> setArchived(String id, {required bool archived}) =>
      _dao.setArchived(id, archived: archived);

  @override
  Future<void> moveToTrash(String id) => _dao.deleteSubject(id);

  @override
  Future<void> restoreFromTrash(String id) => _dao.restoreSubject(id);

  @override
  Future<void> permanentlyDelete(String id) =>
      _dao.permanentlyDeleteSubject(id);
}
