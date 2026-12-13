import 'package:flutter/foundation.dart';

/// Metadados de um arquivo de mídia armazenado localmente e referenciado no SQLite.
@immutable
class MediaAssetEntity {
  const MediaAssetEntity({
    required this.id,
    required this.sha256,
    required this.mimeType,
    required this.localRelPath,
    required this.byteSize,
    required this.createdAt,
    this.originalName,
    this.widthPx,
    this.heightPx,
  });

  final String id;
  final String sha256;
  final String mimeType;
  final String? originalName;
  final String localRelPath;
  final int byteSize;
  final int? widthPx;
  final int? heightPx;
  final DateTime createdAt;

  /// Formata o tamanho em bytes para exibição compacta na interface.
  String get formattedSize {
    if (byteSize < 1024) return '$byteSize B';
    if (byteSize < 1024 * 1024) {
      return '${(byteSize / 1024).toStringAsFixed(1)} KB';
    }
    return '${(byteSize / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
