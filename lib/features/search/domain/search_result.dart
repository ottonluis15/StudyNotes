import 'package:flutter/foundation.dart';

import '../../tags/domain/tag_entity.dart';

@immutable
class SearchResult {
  const SearchResult({
    required this.noteId,
    required this.subjectId,
    required this.subjectName,
    required this.subjectColorHex,
    required this.title,
    required this.snippet,
    required this.updatedAt,
    this.tags = const [],
  });

  final String noteId;
  final String subjectId;
  final String subjectName;
  final String subjectColorHex;
  final String title;
  final String snippet;
  final DateTime updatedAt;
  final List<TagEntity> tags;
}
