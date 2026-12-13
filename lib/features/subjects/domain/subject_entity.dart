import 'package:flutter/foundation.dart';

@immutable
class SubjectEntity {
  const SubjectEntity({
    required this.id,
    required this.name,
    required this.colorHex,
    required this.iconKey,
    required this.sortOrder,
    required this.isArchived,
    required this.noteCount,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.deleteBatchId,
  });

  final String id;
  final String name;
  final String colorHex;
  final String iconKey;
  final String sortOrder;
  final bool isArchived;
  final int noteCount;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final String? deleteBatchId;

  bool get isDeleted => deletedAt != null;
}
