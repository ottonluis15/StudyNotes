import 'package:flutter/foundation.dart';

/// Subpasta opcional dentro de uma matéria para organizar notas relacionadas.
@immutable
class FolderEntity {
  const FolderEntity({
    required this.id,
    required this.subjectId,
    required this.name,
    this.colorHex,
    this.iconKey = 'folder',
    required this.sortOrder,
    required this.noteCount,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String subjectId;
  final String name;
  final String? colorHex;
  final String iconKey;
  final String sortOrder;
  final int noteCount;
  final DateTime createdAt;
  final DateTime updatedAt;
}
