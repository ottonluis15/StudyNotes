// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'note_dao.dart';

// ignore_for_file: type=lint
mixin _$NoteDaoMixin on DatabaseAccessor<AppDatabase> {
  $NotesTableTable get notesTable => attachedDatabase.notesTable;
  $FoldersTableTable get foldersTable => attachedDatabase.foldersTable;
  $SubjectsTableTable get subjectsTable => attachedDatabase.subjectsTable;
  $NoteBlocksTableTable get noteBlocksTable => attachedDatabase.noteBlocksTable;
  $TagsTableTable get tagsTable => attachedDatabase.tagsTable;
  $NoteTagsTableTable get noteTagsTable => attachedDatabase.noteTagsTable;
  $SyncOutboxTableTable get syncOutboxTable => attachedDatabase.syncOutboxTable;
  NoteDaoManager get managers => NoteDaoManager(this);
}

class NoteDaoManager {
  final _$NoteDaoMixin _db;
  NoteDaoManager(this._db);
  $$NotesTableTableTableManager get notesTable =>
      $$NotesTableTableTableManager(_db.attachedDatabase, _db.notesTable);
  $$FoldersTableTableTableManager get foldersTable =>
      $$FoldersTableTableTableManager(_db.attachedDatabase, _db.foldersTable);
  $$SubjectsTableTableTableManager get subjectsTable =>
      $$SubjectsTableTableTableManager(_db.attachedDatabase, _db.subjectsTable);
  $$NoteBlocksTableTableTableManager get noteBlocksTable =>
      $$NoteBlocksTableTableTableManager(
          _db.attachedDatabase, _db.noteBlocksTable);
  $$TagsTableTableTableManager get tagsTable =>
      $$TagsTableTableTableManager(_db.attachedDatabase, _db.tagsTable);
  $$NoteTagsTableTableTableManager get noteTagsTable =>
      $$NoteTagsTableTableTableManager(_db.attachedDatabase, _db.noteTagsTable);
  $$SyncOutboxTableTableTableManager get syncOutboxTable =>
      $$SyncOutboxTableTableTableManager(
          _db.attachedDatabase, _db.syncOutboxTable);
}
