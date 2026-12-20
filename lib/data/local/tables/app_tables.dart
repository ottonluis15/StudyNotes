import 'package:drift/drift.dart';

/// Tabela `subjects`: matérias que agrupam notas.
@DataClassName('SubjectRow')
class SubjectsTable extends Table {
  @override
  String get tableName => 'subjects';

  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get colorHex => text()();
  TextColumn get iconKey => text()();
  TextColumn get sortOrder => text()();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get deleteBatchId => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Tabela `folders`: subpastas opcionais dentro de uma matéria.
@DataClassName('FolderRow')
class FoldersTable extends Table {
  @override
  String get tableName => 'folders';

  TextColumn get id => text()();
  TextColumn get subjectId =>
      text().references(SubjectsTable, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()();
  TextColumn get colorHex => text().nullable()();
  TextColumn get iconKey => text().withDefault(const Constant('folder'))();
  TextColumn get sortOrder => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get deleteBatchId => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Tabela `notes`: arquivos de anotação dentro de uma matéria.
@DataClassName('NoteRow')
class NotesTable extends Table {
  @override
  String get tableName => 'notes';

  TextColumn get id => text()();
  TextColumn get subjectId =>
      text().references(SubjectsTable, #id, onDelete: KeyAction.cascade)();
  TextColumn get folderId => text().nullable().references(
        FoldersTable,
        #id,
        onDelete: KeyAction.setNull,
      )();
  TextColumn get title => text().withDefault(const Constant('Sem título'))();
  TextColumn get previewText => text().withDefault(const Constant(''))();
  BoolColumn get hasDrawings => boolean().withDefault(const Constant(false))();
  BoolColumn get hasMedia => boolean().withDefault(const Constant(false))();
  BoolColumn get isPinned => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get deleteBatchId => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Tabela `tags`: rótulos reutilizáveis entre notas de qualquer matéria.
@DataClassName('TagRow')
class TagsTable extends Table {
  @override
  String get tableName => 'tags';

  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get colorHex => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Tabela associativa N:M `note_tags`.
@DataClassName('NoteTagRow')
class NoteTagsTable extends Table {
  @override
  String get tableName => 'note_tags';

  TextColumn get noteId =>
      text().references(NotesTable, #id, onDelete: KeyAction.cascade)();
  TextColumn get tagId =>
      text().references(TagsTable, #id, onDelete: KeyAction.cascade)();
  IntColumn get createdAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {noteId, tagId};
}

/// Tabela `note_blocks`: blocos ordenados (texto rico, código, imagem, vídeo, lousa).
@DataClassName('NoteBlockRow')
class NoteBlocksTable extends Table {
  @override
  String get tableName => 'note_blocks';

  TextColumn get id => text()();
  TextColumn get noteId =>
      text().references(NotesTable, #id, onDelete: KeyAction.cascade)();
  TextColumn get parentBlockId => text().nullable()();
  TextColumn get type => text()();
  TextColumn get orderKey => text()();
  TextColumn get contentJson => text()();
  TextColumn get plainText => text().withDefault(const Constant(''))();
  TextColumn get mediaId => text().nullable().references(
    MediaAssetsTable,
    #id,
    onDelete: KeyAction.setNull,
  )();
  IntColumn get version => integer().withDefault(const Constant(1))();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Tabela `drawing_strokes`: preparada no schema v1 para uso pleno na Fase 3.
@DataClassName('DrawingStrokeRow')
class DrawingStrokesTable extends Table {
  @override
  String get tableName => 'drawing_strokes';

  TextColumn get id => text()();
  TextColumn get blockId =>
      text().references(NoteBlocksTable, #id, onDelete: KeyAction.cascade)();
  IntColumn get zIndex => integer()();
  TextColumn get toolType => text()();
  IntColumn get colorArgb => integer()();
  RealColumn get baseWidth => real()();
  RealColumn get opacity => real()();
  RealColumn get minX => real()();
  RealColumn get minY => real()();
  RealColumn get maxX => real()();
  RealColumn get maxY => real()();
  IntColumn get pointCount => integer()();
  BlobColumn get pointsBlob => blob()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Tabela `media_assets`: preparada no schema v1 para imagens/thumbnails na Fase 2.
@DataClassName('MediaAssetRow')
class MediaAssetsTable extends Table {
  @override
  String get tableName => 'media_assets';

  TextColumn get id => text()();
  TextColumn get sha256 => text().unique()();
  TextColumn get mimeType => text()();
  TextColumn get originalName => text().nullable()();
  TextColumn get localRelPath => text()();
  TextColumn get thumbRelPath => text().nullable()();
  IntColumn get byteSize => integer()();
  IntColumn get widthPx => integer().nullable()();
  IntColumn get heightPx => integer().nullable()();
  TextColumn get remoteKey => text().nullable()();
  TextColumn get syncStatus =>
      text().withDefault(const Constant('local_only'))();
  IntColumn get createdAt => integer()();
  IntColumn get deletedAt => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Tabela `note_media_refs`: contagem de referências para limpeza segura de mídia.
@DataClassName('NoteMediaRefRow')
class NoteMediaRefsTable extends Table {
  @override
  String get tableName => 'note_media_refs';

  TextColumn get noteId =>
      text().references(NotesTable, #id, onDelete: KeyAction.cascade)();
  TextColumn get mediaId =>
      text().references(MediaAssetsTable, #id, onDelete: KeyAction.cascade)();

  @override
  Set<Column<Object>> get primaryKey => {noteId, mediaId};
}

/// Fila local de mutações para sincronização incremental opcional (Fase 4).
@DataClassName('SyncOutboxRow')
class SyncOutboxTable extends Table {
  @override
  String get tableName => 'sync_outbox';

  IntColumn get seqId => integer().autoIncrement()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get op => text()();
  TextColumn get payloadJson => text()();
  TextColumn get hlc => text()();
  IntColumn get retryCount => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
}

/// Estado de cursores de sincronização (Fase 4).
@DataClassName('SyncStateRow')
class SyncStateTable extends Table {
  @override
  String get tableName => 'sync_state';

  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// Preferências locais persistidas (tema, tamanho da fonte, ajustes da caneta).
@DataClassName('AppSettingRow')
class AppSettingsTable extends Table {
  @override
  String get tableName => 'app_settings';

  TextColumn get key => text()();
  TextColumn get valueJson => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}
