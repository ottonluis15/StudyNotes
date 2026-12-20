import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/drift.dart';

import '../../../data/local/database.dart';
import '../application/document_mapper.dart';
import '../application/note_images.dart';
import '../application/video_link.dart';
import '../domain/ink_stroke.dart';
import '../domain/note_page_config.dart';
import '../presentation/canvas/page_ink_layer.dart';
import '../presentation/canvas/paper_background_painter.dart';
import '../presentation/drawing/drawing_pad.dart';

enum ExportFormat { pdf, markdown }

/// Modo visual para exportação em PDF.
enum PdfExportMode {
  /// Reproduz a folha com pautas/fundo, tinta sobreposta e desenhos nas
  /// posições e proporções exatas.
  visualSheet,

  /// Fundo branco limpo e econômico sem pautas, ideal para impressão.
  cleanDocument,
}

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
  ExportBlock(
    this.row,
    this.depth,
    this.number, {
    Map<String, dynamic>? decodedAttributes,
  }) : attributes = decodedAttributes ??
            (jsonDecode(row.contentJson) as Map<String, dynamic>);

  factory ExportBlock.synthetic({
    required String id,
    required String type,
    required Map<String, dynamic> attributes,
    String plainText = '',
    String? mediaId,
    int depth = 0,
    int number = 0,
  }) {
    final row = NoteBlockRow(
      id: id,
      noteId: '',
      parentBlockId: null,
      type: type,
      orderKey: '',
      contentJson: jsonEncode(attributes),
      plainText: plainText,
      mediaId: mediaId,
      version: 1,
      updatedAt: 0,
      deletedAt: null,
    );
    return ExportBlock(row, depth, number, decodedAttributes: attributes);
  }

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
          ExportNote.drawingAssetKey(row.id),
        pageInkBlockType => 'media/folha-${Uri.encodeComponent(row.id)}.png',
        'image' || canvasImageBlockType =>
          row.mediaId == null ? null : ExportNote.imageAssetKey(row.mediaId!),
        _ => null,
      };
}

/// Snapshot estruturado de uma única folha da nota (Folha 1, 2, 3, ...),
/// agrupando sua configuração, blocos ricos formatados, imagens livres,
/// desenhos livres e traços sobre a folha.
class ExportSheet {
  const ExportSheet({
    required this.pageIndex,
    required this.pageConfig,
    required this.blocks,
    this.floatingImages = const [],
    this.floatingDrawings = const [],
    this.pageStrokes = const [],
    this.pageInkOverlayAsset,
    this.pageInkStandaloneAsset,
    this.pageInkHeight = 0.0,
  });

  final int pageIndex;
  final NotePageConfig pageConfig;
  final List<ExportBlock> blocks;
  final List<FloatingImageItem> floatingImages;
  final List<FloatingDrawingItem> floatingDrawings;
  final List<InkStroke> pageStrokes;

  /// PNG transparente apenas com os traços da folha, para sobrepor ao texto no
  /// modo `PdfExportMode.visualSheet`.
  final String? pageInkOverlayAsset;

  /// PNG composto com papel e fundo, usado no Markdown e modo limpo.
  final String? pageInkStandaloneAsset;

  final double pageInkHeight;
}

class ExportNote {
  ExportNote(
    this.title,
    this.blocks,
    this.assets, {
    this.overlayAssets = const {},
    this.tags = const [],
    this.pageConfig = const NotePageConfig(),
    this.sheets = const [],
  });

  final String title;
  final List<ExportBlock> blocks;
  final Map<String, Uint8List> assets;
  final Map<String, Uint8List> overlayAssets;
  final List<String> tags;
  final NotePageConfig pageConfig;
  final List<ExportSheet> sheets;

  String get fileStem => sanitizeFileStem(title, fallback: 'Nota');

  static String drawingAssetKey(String id) =>
      'media/desenho-${Uri.encodeComponent(id)}.png';

  static String imageAssetKey(String mediaId) => 'media/$mediaId.png';

  static String _pageInkOverlayKey(int pageIndex) =>
      'media/tinta-p$pageIndex.png';

  static String _pageInkStandaloneKey(int pageIndex) =>
      'media/folha-p$pageIndex.png';

  static List<ExportBlock> _blocksFromRows(List<NoteBlockRow> rows) {
    final groups = <String?, List<NoteBlockRow>>{};
    for (final row in rows) {
      if (DocumentMapper.isCanvasMetaType(row.type)) continue;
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
    return blocks;
  }

  static List<ExportBlock> _blocksFromSheetJson(Map<String, dynamic>? docJson) {
    if (docJson == null) return const [];
    final doc = DocumentMapper.documentFromSheetJson(docJson);
    final mapped = DocumentMapper.toBlockWriteModels(doc);
    final rows = [
      for (final b in mapped.blocks)
        if (!DocumentMapper.isCanvasMetaType(b.type))
          NoteBlockRow(
            id: b.id,
            noteId: '',
            parentBlockId: b.parentBlockId,
            type: b.type,
            orderKey: b.orderKey,
            contentJson: b.contentJson,
            plainText: b.plainText,
            mediaId: b.mediaId,
            version: 1,
            updatedAt: 0,
            deletedAt: null,
          ),
    ];
    return _blocksFromRows(rows);
  }

  static Future<Uint8List?> _rasterizeDrawing({
    required List<InkStroke> strokes,
    required DrawingPaperStyle paper,
    required int backgroundColorArgb,
    required List<DrawingTextBox> textBoxes,
    required bool fallbackIsDark,
    double? targetWidth,
    double? targetHeight,
  }) async {
    final outW = (targetWidth ?? inkPage.width).clamp(240.0, 1400.0).toInt();
    final outH = (targetHeight ?? inkPage.height).clamp(180.0, 1200.0).toInt();
    final recorder = ui.PictureRecorder();
    InkPagePainter(
      strokes,
      paper: paper,
      backgroundColorArgb: backgroundColorArgb,
      fallbackIsDark: fallbackIsDark,
      textBoxes: textBoxes,
    ).paint(
      ui.Canvas(recorder),
      ui.Size(outW.toDouble(), outH.toDouble()),
    );
    final picture = recorder.endRecording();
    late final ui.Image image;
    try {
      image = await picture.toImage(outW, outH);
    } finally {
      picture.dispose();
    }
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  }

  static Future<Uint8List?> _rasterizePageInk({
    required List<InkStroke> strokes,
    required NotePageConfig sheetConfig,
    required double height,
    required bool transparentBackground,
  }) async {
    final exportSize = ui.Size(sheetConfig.pageWidth, height);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final isDark =
        sheetConfig.isDarkBackground(const ui.Color(0xFFFFFFFF));
    if (!transparentBackground) {
      PaperBackgroundPainter.paintPaper(
        canvas,
        exportSize,
        config: sheetConfig,
        themeSurface: const ui.Color(0xFFFFFFFF),
      );
    }
    for (final s in strokes) {
      UnifiedInkStrokesPainter.paintStroke(
        canvas,
        s,
        isDarkBackground: isDark,
      );
    }
    final picture = recorder.endRecording();
    late final ui.Image image;
    try {
      image = await picture.toImage(
        exportSize.width.toInt(),
        exportSize.height.toInt(),
      );
    } finally {
      picture.dispose();
    }
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  }

  static Future<Uint8List?> _decodeMediaImage(
    NoteImages images,
    String mediaId,
  ) async {
    try {
      final file = await images.file(mediaId);
      if (!await file.exists()) return null;
      final codec = await ui.instantiateImageCodec(
        await file.readAsBytes(),
        targetWidth: 1600,
        allowUpscaling: false,
      );
      final ui.Image image;
      try {
        image = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) return null;
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } catch (_) {
      return null;
    }
  }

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

    final canvasState = DocumentMapper.extractCanvasState(rows);
    final assets = <String, Uint8List>{};
    final overlayAssets = <String, Uint8List>{};
    final sheets = <ExportSheet>[];

    Future<void> prepareAssetsForSheet({
      required List<ExportBlock> sheetBlocks,
      required List<FloatingImageItem> floatingImages,
      required List<FloatingDrawingItem> floatingDrawings,
      required NotePageConfig sheetConfig,
    }) async {
      final fallbackIsDark =
          sheetConfig.isDarkBackground(const ui.Color(0xFFFFFFFF));

      for (final b in sheetBlocks) {
        final key = b.asset;
        if (key == null || assets.containsKey(key)) continue;
        if (b.type == 'drawing' || b.type == canvasDrawingBlockType) {
          final strokes = (b.attributes['ink'] as List? ?? const [])
              .whereType<Map>()
              .map(InkStroke.read)
              .toList();
          final paper = DrawingPaperStyle.fromKey(b.attributes['paper']);
          final bgColor =
              (b.attributes['bgColor'] as num?)?.toInt() ?? 0xFFFFFFFF;
          final textBoxes =
              DrawingTextBox.listFromJson(b.attributes['textBoxes']);
          final bytes = await _rasterizeDrawing(
            strokes: strokes,
            paper: paper,
            backgroundColorArgb: bgColor,
            textBoxes: textBoxes,
            fallbackIsDark: fallbackIsDark,
          );
          if (bytes != null) assets[key] = bytes;
        } else if (b.row.mediaId != null) {
          final bytes = await _decodeMediaImage(images, b.row.mediaId!);
          if (bytes != null) assets[key] = bytes;
        }
      }

      for (final img in floatingImages) {
        final key = imageAssetKey(img.mediaId);
        if (assets.containsKey(key)) continue;
        final bytes = await _decodeMediaImage(images, img.mediaId);
        if (bytes != null) assets[key] = bytes;
      }

      for (final drw in floatingDrawings) {
        final key = drawingAssetKey(drw.id);
        if (assets.containsKey(key)) continue;
        final bytes = await _rasterizeDrawing(
          strokes: drw.strokes,
          paper: drw.paper,
          backgroundColorArgb: drw.backgroundColorArgb,
          textBoxes: drw.textBoxes,
          fallbackIsDark: fallbackIsDark,
          targetWidth: drw.width * 2.0,
          targetHeight: drw.height * 2.0,
        );
        if (bytes != null) assets[key] = bytes;
      }
    }

    Future<ExportSheet> buildSheet({
      required int pageIndex,
      required NotePageConfig sheetConfig,
      required List<ExportBlock> sheetBlocks,
      required List<FloatingImageItem> floatingImages,
      required List<FloatingDrawingItem> floatingDrawings,
      required List<InkStroke> pageStrokes,
    }) async {
      await prepareAssetsForSheet(
        sheetBlocks: sheetBlocks,
        floatingImages: floatingImages,
        floatingDrawings: floatingDrawings,
        sheetConfig: sheetConfig,
      );

      String? overlayKey;
      String? standaloneKey;
      var inkH = 0.0;
      if (pageStrokes.isNotEmpty) {
        var maxY = 480.0;
        for (final s in pageStrokes) {
          maxY = math.max(maxY, s.bounds.bottom + 48.0);
        }
        inkH = maxY.clamp(480.0, math.max(sheetConfig.pageHeight, 2600.0));
        overlayKey = _pageInkOverlayKey(pageIndex);
        standaloneKey = _pageInkStandaloneKey(pageIndex);
        final overlayBytes = await _rasterizePageInk(
          strokes: pageStrokes,
          sheetConfig: sheetConfig,
          height: inkH,
          transparentBackground: true,
        );
        if (overlayBytes != null) overlayAssets[overlayKey] = overlayBytes;
        final standaloneBytes = await _rasterizePageInk(
          strokes: pageStrokes,
          sheetConfig: sheetConfig,
          height: inkH,
          transparentBackground: false,
        );
        if (standaloneBytes != null) assets[standaloneKey] = standaloneBytes;
      }

      return ExportSheet(
        pageIndex: pageIndex,
        pageConfig: sheetConfig,
        blocks: sheetBlocks,
        floatingImages: floatingImages,
        floatingDrawings: floatingDrawings,
        pageStrokes: pageStrokes,
        pageInkOverlayAsset: overlayKey,
        pageInkStandaloneAsset: standaloneKey,
        pageInkHeight: inkH,
      );
    }

    // Folha 0 (principal)
    sheets.add(
      await buildSheet(
        pageIndex: 0,
        sheetConfig: canvasState.pageConfig,
        sheetBlocks: _blocksFromRows(rows),
        floatingImages: canvasState.floatingImages,
        floatingDrawings: canvasState.floatingDrawings,
        pageStrokes: canvasState.pageStrokes,
      ),
    );

    // Folhas extras (Folhas 2, 3, ...)
    for (var i = 0; i < canvasState.extraPages.length; i++) {
      final extra = canvasState.extraPages[i];
      sheets.add(
        await buildSheet(
          pageIndex: i + 1,
          sheetConfig: extra.pageConfig,
          sheetBlocks: _blocksFromSheetJson(extra.documentJson),
          floatingImages: extra.floatingImages,
          floatingDrawings: extra.floatingDrawings,
          pageStrokes: extra.pageStrokes,
        ),
      );
    }

    // Lista plana `blocks` mantida para compatibilidade retroativa.
    final flatBlocks = <ExportBlock>[
      for (final s in sheets) ...s.blocks,
    ];

    return ExportNote(
      title,
      flatBlocks,
      assets,
      overlayAssets: overlayAssets,
      tags: tags,
      pageConfig: canvasState.pageConfig,
      sheets: List.unmodifiable(sheets),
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
