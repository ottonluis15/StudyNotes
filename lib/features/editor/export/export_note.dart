import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/drift.dart';

import '../../../data/local/database.dart';
import '../application/note_images.dart';
import '../application/video_link.dart';
import '../domain/ink_stroke.dart';
import '../domain/note_page_config.dart';
import '../presentation/canvas/page_ink_layer.dart';
import '../presentation/canvas/paper_background_painter.dart';
import '../presentation/drawing/drawing_pad.dart';

enum ExportFormat { pdf, markdown }

/// Sanitiza um título ou nome de matéria para uso seguro como nome de arquivo
/// em Windows, macOS, Linux, Android e iOS.
String sanitizeFileStem(String raw, {String fallback = 'Nota'}) {
  var name = raw.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_').trim();
  name = String.fromCharCodes(name.runes.take(90))
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (name.isEmpty) return fallback;
  if (RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)',
    caseSensitive: false,
  ).hasMatch(name)) {
    name = '_$name';
  }
  return name;
}

class ExportFile {
  const ExportFile(this.name, this.bytes);

  final String name;
  final Uint8List bytes;
}

class ExportBlock {
  ExportBlock(this.row, this.depth, this.number)
      : attributes = jsonDecode(row.contentJson) as Map<String, dynamic>;

  final NoteBlockRow row;
  final int depth;
  final int number;
  final Map<String, dynamic> attributes;

  String get type => row.type;

  Iterable<Map> get runs =>
      (attributes['delta'] as List? ?? const []).whereType<Map>();

  String get code => attributes['code'] as String? ?? row.plainText;

  String get url => attributes['url'] as String? ?? row.plainText;

  String get caption => (attributes['caption'] as String? ?? '').trim();

  List<VideoBookmark> get videoBookmarks =>
      VideoBookmark.listFromJson(attributes['bookmarks']);

  bool get checked => attributes['checked'] == true;

  String get indent => '    ' * depth;

  int get heading =>
      type.startsWith('heading_') ? int.parse(type.substring(8)) : 0;

  String? get asset => switch (type) {
        'drawing' || canvasDrawingBlockType =>
          'media/desenho-${Uri.encodeComponent(row.id)}.png',
        pageInkBlockType => 'media/folha-${Uri.encodeComponent(row.id)}.png',
        'image' || canvasImageBlockType =>
          row.mediaId == null ? null : 'media/${row.mediaId}.png',
        _ => null,
      };
}

class ExportNote {
  ExportNote(
    this.title,
    this.blocks,
    this.assets, {
    this.tags = const [],
    this.pageConfig = const NotePageConfig(),
  });

  final String title;
  final List<ExportBlock> blocks;
  final Map<String, Uint8List> assets;
  final List<String> tags;
  final NotePageConfig pageConfig;

  String get fileStem => sanitizeFileStem(title, fallback: 'Nota');

  static Future<ExportNote> load(
    AppDatabase db,
    NoteImages images,
    String id,
  ) async {
    final (title, rows, tags) = await db.transaction(() async {
      final note = await (db.select(db.notesTable)
            ..where((t) => t.id.equals(id) & t.deletedAt.isNull()))
          .getSingle();
      final blockRows = await db.noteDao.getBlocksForNote(id);
      final tagRows = await db.customSelect(
        'SELECT t.name FROM tags t '
        'INNER JOIN note_tags nt ON nt.tag_id = t.id '
        'WHERE nt.note_id = ? AND nt.deleted_at IS NULL AND t.deleted_at IS NULL '
        'ORDER BY t.name COLLATE NOCASE ASC',
        variables: [Variable.withString(id)],
      ).get();
      return (
        note.title,
        blockRows,
        tagRows.map((r) => r.read<String>('name')).toList(),
      );
    });

    var pageConfig = const NotePageConfig();
    final pageConfigsByIndex = <int, NotePageConfig>{};
    final filteredRows = <NoteBlockRow>[];
    for (final row in rows) {
      if (row.type == pageConfigBlockType) {
        try {
          pageConfig = NotePageConfig.fromJson(
            jsonDecode(row.contentJson) as Map<String, dynamic>,
          );
          pageConfigsByIndex[0] = pageConfig;
        } catch (_) {}
      } else {
        if (row.type == pageSheetBlockType) {
          try {
            final map = jsonDecode(row.contentJson) as Map<String, dynamic>;
            final idx = (map['pageIndex'] as num?)?.toInt() ?? 1;
            final rawCfg = map['pageConfig'];
            if (rawCfg is Map<String, dynamic>) {
              pageConfigsByIndex[idx] = NotePageConfig.fromJson(rawCfg);
            }
          } catch (_) {}
        }
        filteredRows.add(row);
      }
    }

    final groups = <String?, List<NoteBlockRow>>{};
    for (final row in filteredRows) {
      (groups[row.parentBlockId] ??= []).add(row);
    }
    final blocks = <ExportBlock>[];
    void visit(String? parent, int depth) {
      var number = 0;
      for (final row in groups[parent] ?? const <NoteBlockRow>[]) {
        number = row.type == 'numbered_list' ? number + 1 : 0;
        blocks.add(ExportBlock(row, depth, number));
        visit(row.id, depth + 1);
      }
    }

    visit(null, 0);
    final assets = <String, Uint8List>{};
    for (final b in blocks) {
      final name = b.asset;
      if (name == null || assets.containsKey(name)) continue;
      late final ui.Image image;
      if (b.type == 'drawing' || b.type == canvasDrawingBlockType) {
        final recorder = ui.PictureRecorder();
        final strokes = (b.attributes['ink'] as List? ?? const [])
            .cast<Map>()
            .map(InkStroke.read)
            .toList();
        final paper = DrawingPaperStyle.fromKey(b.attributes['paper']);
        final bgColor =
            (b.attributes['bgColor'] as num?)?.toInt() ?? 0xFFFFFFFF;
        final textBoxes = DrawingTextBox.listFromJson(b.attributes['textBoxes']);
        InkPagePainter(
          strokes,
          paper: paper,
          backgroundColorArgb: bgColor,
          textBoxes: textBoxes,
        ).paint(ui.Canvas(recorder), inkPage);
        final picture = recorder.endRecording();
        try {
          image = await picture.toImage(
            inkPage.width.toInt(),
            inkPage.height.toInt(),
          );
        } finally {
          picture.dispose();
        }
      } else if (b.type == pageInkBlockType) {
        final strokes = (b.attributes['ink'] as List? ?? const [])
            .cast<Map>()
            .map(InkStroke.read)
            .toList();
        if (strokes.isEmpty) continue;
        // Recorta verticalmente ao redor do conteúdo desenhado (ou folha inteira).
        var maxY = 480.0;
        for (final s in strokes) {
          maxY = math.max(maxY, s.bounds.bottom + 48);
        }
        final pageIdx = (b.attributes['pageIndex'] as num?)?.toInt() ?? 0;
        final sheetConfig = pageConfigsByIndex[pageIdx] ?? pageConfig;
        final exportSize = ui.Size(
          sheetConfig.pageWidth,
          maxY.clamp(480.0, 2600.0),
        );
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        PaperBackgroundPainter.paintPaper(
          canvas,
          exportSize,
          config: sheetConfig,
          themeSurface: const ui.Color(0xFFFFFFFF),
        );
        final isDark =
            sheetConfig.isDarkBackground(const ui.Color(0xFFFFFFFF));
        for (final s in strokes) {
          UnifiedInkStrokesPainter.paintStroke(
            canvas,
            s,
            isDarkBackground: isDark,
          );
        }
        final picture = recorder.endRecording();
        try {
          image = await picture.toImage(
            exportSize.width.toInt(),
            exportSize.height.toInt(),
          );
        } finally {
          picture.dispose();
        }
      } else {
        final file = await images.file(b.row.mediaId!);
        final codec = await ui.instantiateImageCodec(
          await file.readAsBytes(),
          targetWidth: 1600,
          allowUpscaling: false,
        );
        try {
          image = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('Falha ao converter imagem.');
        assets[name] =
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    }
    return ExportNote(
      title,
      blocks,
      assets,
      tags: tags,
      pageConfig: pageConfig,
    );
  }
}

/// Snapshot completo de uma matéria e todas as suas notas ativas para exportação
/// em PDF unificado ou pacote Markdown (.zip).
class ExportSubject {
  ExportSubject(this.name, this.notes);

  final String name;
  final List<ExportNote> notes;

  String get fileStem => sanitizeFileStem(name, fallback: 'Materia');

  static Future<ExportSubject> load(
    AppDatabase db,
    NoteImages images,
    String subjectId,
  ) async {
    final subject = await (db.select(db.subjectsTable)
          ..where((t) => t.id.equals(subjectId) & t.deletedAt.isNull()))
        .getSingle();
    final noteRows = await (db.select(db.notesTable)
          ..where(
            (t) => t.subjectId.equals(subjectId) & t.deletedAt.isNull(),
          )
          ..orderBy([
            (t) => OrderingTerm.desc(t.isPinned),
            (t) => OrderingTerm.desc(t.updatedAt),
          ]))
        .get();

    final notes = <ExportNote>[];
    for (final row in noteRows) {
      notes.add(await ExportNote.load(db, images, row.id));
    }
    return ExportSubject(subject.name, notes);
  }
}
