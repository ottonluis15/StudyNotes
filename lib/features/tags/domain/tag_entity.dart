import 'package:flutter/foundation.dart';

@immutable
class TagEntity {
  const TagEntity({
    required this.id,
    required this.name,
    required this.colorHex,
    this.noteCount = 0,
  });

  final String id;
  final String name;
  final String colorHex;
  final int noteCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is TagEntity && other.id == id);

  @override
  int get hashCode => id.hashCode;
}
