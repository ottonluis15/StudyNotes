import 'package:flutter/foundation.dart';

import '../../tags/domain/tag_entity.dart';

@immutable
class NoteEntity {
  const NoteEntity({
    required this.id,
    required this.subjectId,
    required this.subjectName,
    required this.subjectColorHex,
    this.folderId,
    this.folderName,
    required this.title,
    required this.previewText,
    required this.hasDrawings,
    required this.hasMedia,
    required this.isPinned,
    required this.tags,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.subjectDeleted = false,
  });

  final String id;
  final String subjectId;
  final String subjectName;
  final String subjectColorHex;
  final String? folderId;
  final String? folderName;
  final String title;
  final String previewText;
  final bool hasDrawings;
  final bool hasMedia;
  final bool isPinned;
  final List<TagEntity> tags;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final bool subjectDeleted;

  bool get isDeleted => deletedAt != null;
}
