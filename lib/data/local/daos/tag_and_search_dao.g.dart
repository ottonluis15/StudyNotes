// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tag_and_search_dao.dart';

// ignore_for_file: type=lint
mixin _$TagAndSearchDaoMixin on DatabaseAccessor<AppDatabase> {
  $TagsTableTable get tagsTable => attachedDatabase.tagsTable;
  $NoteTagsTableTable get noteTagsTable => attachedDatabase.noteTagsTable;
  $NotesTableTable get notesTable => attachedDatabase.notesTable;
  $SubjectsTableTable get subjectsTable => attachedDatabase.subjectsTable;
  $SyncOutboxTableTable get syncOutboxTable => attachedDatabase.syncOutboxTable;
  TagAndSearchDaoManager get managers => TagAndSearchDaoManager(this);
}

class TagAndSearchDaoManager {
  final _$TagAndSearchDaoMixin _db;
  TagAndSearchDaoManager(this._db);
  $$TagsTableTableTableManager get tagsTable =>
      $$TagsTableTableTableManager(_db.attachedDatabase, _db.tagsTable);
  $$NoteTagsTableTableTableManager get noteTagsTable =>
      $$NoteTagsTableTableTableManager(_db.attachedDatabase, _db.noteTagsTable);
  $$NotesTableTableTableManager get notesTable =>
      $$NotesTableTableTableManager(_db.attachedDatabase, _db.notesTable);
  $$SubjectsTableTableTableManager get subjectsTable =>
      $$SubjectsTableTableTableManager(_db.attachedDatabase, _db.subjectsTable);
  $$SyncOutboxTableTableTableManager get syncOutboxTable =>
      $$SyncOutboxTableTableTableManager(
          _db.attachedDatabase, _db.syncOutboxTable);
}
