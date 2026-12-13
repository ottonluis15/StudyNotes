// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'subject_dao.dart';

// ignore_for_file: type=lint
mixin _$SubjectDaoMixin on DatabaseAccessor<AppDatabase> {
  $SubjectsTableTable get subjectsTable => attachedDatabase.subjectsTable;
  $NotesTableTable get notesTable => attachedDatabase.notesTable;
  $SyncOutboxTableTable get syncOutboxTable => attachedDatabase.syncOutboxTable;
  SubjectDaoManager get managers => SubjectDaoManager(this);
}

class SubjectDaoManager {
  final _$SubjectDaoMixin _db;
  SubjectDaoManager(this._db);
  $$SubjectsTableTableTableManager get subjectsTable =>
      $$SubjectsTableTableTableManager(_db.attachedDatabase, _db.subjectsTable);
  $$NotesTableTableTableManager get notesTable =>
      $$NotesTableTableTableManager(_db.attachedDatabase, _db.notesTable);
  $$SyncOutboxTableTableTableManager get syncOutboxTable =>
      $$SyncOutboxTableTableTableManager(
          _db.attachedDatabase, _db.syncOutboxTable);
}
