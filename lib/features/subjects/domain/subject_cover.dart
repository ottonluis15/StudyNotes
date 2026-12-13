import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';
import '../../../data/local/database.dart';
import '../../editor/domain/ink_stroke.dart';
import '../../editor/domain/note_page_config.dart';

/// Dimensões lógicas do canvas de desenho de capa de matéria.
const double kCoverCanvasWidth = 600.0;
const double kCoverCanvasHeight = 760.0;

enum SubjectCoverKind {
  /// Capa automática: miniatura da primeira nota criada na matéria.
  auto('auto'),

  /// Capa personalizada usando uma imagem local (`media_assets`).
  image('image'),

  /// Capa personalizada desenhada à mão dentro do aplicativo.
  drawing('drawing');

  const SubjectCoverKind(this.key);
  final String key;

  static SubjectCoverKind fromKey(Object? raw) {
    for (final k in values) {
      if (k.key == raw) return k;
    }
    return SubjectCoverKind.auto;
  }
}

/// Configuração persistida da capa de uma matéria (guardada em `app_settings`
/// para compatibilidade total com SQLite v2 e `.studybackup`).
@immutable
class SubjectCover {
  const SubjectCover({
    this.kind = SubjectCoverKind.auto,
    this.mediaId,
    this.backgroundColorArgb = 0xFFFFFFFF,
    this.paper = DrawingPaperStyle.blank,
    this.strokes = const [],
  });

  const SubjectCover.auto() : this(kind: SubjectCoverKind.auto);

  const SubjectCover.image(String mediaId)
      : this(kind: SubjectCoverKind.image, mediaId: mediaId);

  const SubjectCover.drawing({
    required int backgroundColorArgb,
    DrawingPaperStyle paper = DrawingPaperStyle.blank,
    required List<InkStroke> strokes,
  }) : this(
          kind: SubjectCoverKind.drawing,
          backgroundColorArgb: backgroundColorArgb,
          paper: paper,
          strokes: strokes,
        );

  final SubjectCoverKind kind;
  final String? mediaId;
  final int backgroundColorArgb;
  final DrawingPaperStyle paper;
  final List<InkStroke> strokes;

  NotePageConfig get drawingPageConfig => NotePageConfig(
        paper: paper,
        backgroundColorArgb: backgroundColorArgb,
        followTheme: false,
        pageHeight: kCoverCanvasHeight,
      );

  Map<String, dynamic> toJson() => {
        'kind': kind.key,
        if (mediaId != null) 'mediaId': mediaId,
        'bgColor': backgroundColorArgb,
        'paper': paper.key,
        if (kind == SubjectCoverKind.drawing)
          'strokes': [for (final s in strokes) s.attributes],
      };

  static SubjectCover fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const SubjectCover.auto();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const SubjectCover.auto();
      final kind = SubjectCoverKind.fromKey(decoded['kind']);
      final mediaId = decoded['mediaId'] as String?;
      final bg = (decoded['bgColor'] as num?)?.toInt() ?? 0xFFFFFFFF;
      final paper = DrawingPaperStyle.fromKey(decoded['paper']);
      final parsedStrokes = <InkStroke>[];
      for (final item in decoded['strokes'] as List? ?? const []) {
        if (item is Map) {
          try {
            parsedStrokes.add(InkStroke.read(item));
          } catch (_) {}
        }
      }
      if (kind == SubjectCoverKind.image &&
          (mediaId == null || mediaId.isEmpty)) {
        return const SubjectCover.auto();
      }
      return SubjectCover(
        kind: kind,
        mediaId: mediaId,
        backgroundColorArgb: bg,
        paper: paper,
        strokes: List.unmodifiable(parsedStrokes),
      );
    } catch (_) {
      return const SubjectCover.auto();
    }
  }
}

/// Resumo da primeira nota criada dentro de uma matéria (usada como capa padrão).
@immutable
class SubjectFirstNoteRef {
  const SubjectFirstNoteRef({
    required this.noteId,
    required this.title,
    required this.previewText,
    required this.updatedAtMs,
  });

  final String noteId;
  final String title;
  final String previewText;
  final int updatedAtMs;
}

/// Leitura e gravação reativa das capas de matérias em `app_settings`.
class SubjectCoverStore {
  SubjectCoverStore(this.db);

  final AppDatabase db;

  static String settingKey(String subjectId) => 'subject_cover:$subjectId';

  Stream<SubjectCover> watchCover(String subjectId) {
    return db.settingsDao
        .watchSetting(settingKey(subjectId))
        .map(SubjectCover.fromJsonString);
  }

  Future<SubjectCover> getCover(String subjectId) async {
    final raw = await db.settingsDao.getSetting(settingKey(subjectId));
    return SubjectCover.fromJsonString(raw);
  }

  Future<void> saveCover(String subjectId, SubjectCover cover) {
    return db.settingsDao.setSetting(
      settingKey(subjectId),
      jsonEncode(cover.toJson()),
    );
  }

  /// Observa a primeira nota criada (`created_at ASC`) de uma matéria ativa.
  Stream<SubjectFirstNoteRef?> watchFirstCreatedNote(String subjectId) {
    return db
        .customSelect(
          'SELECT id, title, preview_text, updated_at '
          'FROM notes '
          'WHERE subject_id = ? AND deleted_at IS NULL '
          'ORDER BY created_at ASC '
          'LIMIT 1',
          variables: [Variable.withString(subjectId)],
          readsFrom: {db.notesTable},
        )
        .watchSingleOrNull()
        .map((row) {
      if (row == null) return null;
      return SubjectFirstNoteRef(
        noteId: row.read<String>('id'),
        title: row.read<String>('title'),
        previewText: row.read<String>('preview_text'),
        updatedAtMs: row.read<int>('updated_at'),
      );
    });
  }
}

final subjectCoverStoreProvider = Provider<SubjectCoverStore>((ref) {
  return SubjectCoverStore(ref.watch(databaseProvider));
});

final subjectCoverProvider =
    StreamProvider.family<SubjectCover, String>((ref, subjectId) {
  return ref.watch(subjectCoverStoreProvider).watchCover(subjectId);
});

final subjectFirstNoteProvider =
    StreamProvider.family<SubjectFirstNoteRef?, String>((ref, subjectId) {
  return ref.watch(subjectCoverStoreProvider).watchFirstCreatedNote(subjectId);
});
