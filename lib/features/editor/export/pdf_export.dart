import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../domain/ink_stroke.dart';
import '../domain/note_page_config.dart';
import 'export_note.dart';

class _PdfFonts {
  const _PdfFonts(this.base, this.bold, this.italic, this.boldItalic, this.mono);

  final pw.Font base;
  final pw.Font bold;
  final pw.Font italic;
  final pw.Font boldItalic;
  final pw.Font mono;

  pw.ThemeData get theme => pw.ThemeData.withFont(
        base: base,
        bold: bold,
        italic: italic,
        boldItalic: boldItalic,
      );

  static Future<_PdfFonts> load() async {
    Future<pw.Font> loadFont(String path) async =>
        pw.Font.ttf(await rootBundle.load(path));
    final loaded = await Future.wait([
      loadFont('assets/fonts/roboto-regular.ttf'),
      loadFont('assets/fonts/roboto-bold.ttf'),
      loadFont('assets/fonts/roboto-italic.ttf'),
      loadFont('assets/fonts/roboto-bolditalic.ttf'),
      loadFont('assets/fonts/DejaVuSansMono.ttf'),
    ]);
    return _PdfFonts(loaded[0], loaded[1], loaded[2], loaded[3], loaded[4]);
  }
}

PdfColor _pdfColorFromArgb(int argb) => PdfColor.fromInt(argb);

PdfColor _pdfColorFromUi(Color c) => PdfColor.fromInt(c.toARGB32());

pw.TextSpan _span(
  Map op,
  pw.Font mono, {
  PdfColor? baseColor,
  PdfColor? linkColor,
}) {
  final a = op['attributes'] as Map? ?? {};
  final url = a['href'] as String?;
  final text = op['insert'];
  return pw.TextSpan(
    text: text is String ? text : '',
    annotation: url == null ? null : pw.AnnotationUrl(url),
    style: pw.TextStyle(
      fontWeight: a['bold'] == true ? pw.FontWeight.bold : null,
      fontStyle: a['italic'] == true ? pw.FontStyle.italic : null,
      font: a['code'] == true ? mono : null,
      color: url != null ? (linkColor ?? PdfColors.blue800) : baseColor,
      decoration: pw.TextDecoration.combine([
        if (a['underline'] == true || url != null) pw.TextDecoration.underline,
        if (a['strikethrough'] == true) pw.TextDecoration.lineThrough,
      ]),
    ),
  );
}

List<pw.Widget> _buildBlockWidgets(
  List<ExportBlock> blocks,
  Map<String, pw.MemoryImage> images,
  _PdfFonts fonts, {
  required double contentWidth,
  required bool isDark,
  required PdfColor textColor,
  required PdfColor mutedColor,
  required double fontScale,
}) {
  final items = <pw.Widget>[];
  final codeBg = isDark ? const PdfColor.fromInt(0xFF1E293B) : PdfColors.grey100;
  final codeBorder =
      isDark ? const PdfColor.fromInt(0xFF334155) : PdfColors.grey300;
  final linkColor =
      isDark ? const PdfColor.fromInt(0xFF60A5FA) : PdfColors.blue800;

  for (final b in blocks) {
    final asset = b.asset;
    if (asset != null) {
      final image = images[asset];
      if (image == null) continue;
      final factor = b.type == 'canvas_image'
          ? (((b.attributes['w'] as num?)?.toDouble() ?? 340.0) / 860.0)
              .clamp(0.2, 1.0)
              .toDouble()
          : (b.attributes['width'] as num? ?? 0.8).clamp(0.15, 1.0).toDouble();
      final width = contentWidth * factor;
      final height = math.min(
        460.0 * fontScale,
        width * (image.height ?? 1) / math.max(1, image.width ?? 1),
      );
      final align = switch (b.attributes['align']) {
        'left' => pw.Alignment.centerLeft,
        'right' => pw.Alignment.centerRight,
        _ => pw.Alignment.center,
      };
      items.add(
        pw.Align(
          alignment: align,
          child: pw.Image(
            image,
            width: width,
            height: height,
            fit: pw.BoxFit.contain,
          ),
        ),
      );
      if (b.caption.isNotEmpty) {
        items.add(pw.SizedBox(height: 3 * fontScale));
        items.add(
          pw.Align(
            alignment: align,
            child: pw.Text(
              b.caption,
              style: pw.TextStyle(
                fontSize: 9.5 * fontScale,
                fontStyle: pw.FontStyle.italic,
                color: mutedColor,
              ),
            ),
          ),
        );
      }
    } else if (b.type == 'divider') {
      items.add(pw.Divider(color: mutedColor));
    } else if (b.type == 'code') {
      final lang = (b.attributes['language'] as String? ?? '').trim();
      items.add(
        pw.Container(
          width: double.infinity,
          padding: pw.EdgeInsets.all(10 * fontScale),
          decoration: pw.BoxDecoration(
            color: codeBg,
            borderRadius:
                pw.BorderRadius.all(pw.Radius.circular(6 * fontScale)),
            border: pw.Border.all(color: codeBorder),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              if (lang.isNotEmpty) ...[
                pw.Text(
                  lang,
                  style: pw.TextStyle(
                    font: fonts.mono,
                    fontSize: 8.5 * fontScale,
                    color: mutedColor,
                  ),
                ),
                pw.SizedBox(height: 4 * fontScale),
              ],
              pw.Text(
                b.code,
                style: pw.TextStyle(
                  font: fonts.mono,
                  fontSize: 10 * fontScale,
                  color: textColor,
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      final prefix = switch (b.type) {
        'bullet_list' => '•  ',
        'numbered_list' => '${b.number}.  ',
        'checklist' => b.checked ? '[x]  ' : '[ ]  ',
        'quote' => '│  ',
        _ => '',
      };
      final spans = <pw.TextSpan>[
        pw.TextSpan(
          text: '${'    ' * b.depth}$prefix',
          style: pw.TextStyle(color: textColor),
        ),
      ];
      if (b.type == 'video') {
        spans.add(
          pw.TextSpan(
            text: b.url,
            annotation: pw.AnnotationUrl(b.url),
            style: pw.TextStyle(
              color: linkColor,
              decoration: pw.TextDecoration.underline,
            ),
          ),
        );
      } else if (b.runs.isEmpty) {
        spans.add(
          pw.TextSpan(
            text: b.row.plainText,
            style: pw.TextStyle(color: textColor),
          ),
        );
      } else {
        spans.addAll(
          b.runs.map(
            (op) => _span(
              op,
              fonts.mono,
              baseColor: textColor,
              linkColor: linkColor,
            ),
          ),
        );
      }
      items.add(
        pw.RichText(
          overflow: pw.TextOverflow.span,
          text: pw.TextSpan(
            style: pw.TextStyle(
              fontSize:
                  (b.heading > 0 ? 22.0 - b.heading * 2 : 12.5) * fontScale,
              fontWeight: b.heading > 0 ? pw.FontWeight.bold : null,
              fontStyle: b.type == 'quote' ? pw.FontStyle.italic : null,
              color: textColor,
            ),
            children: spans,
          ),
        ),
      );
      if (b.type == 'video' && b.videoBookmarks.isNotEmpty) {
        for (final mark in b.videoBookmarks) {
          items.add(
            pw.Padding(
              padding: pw.EdgeInsets.only(
                left: 14 * fontScale,
                top: 2 * fontScale,
              ),
              child: pw.Text(
                '• ${mark.formattedTime} — ${mark.label}',
                style: pw.TextStyle(
                  fontSize: 10 * fontScale,
                  color: mutedColor,
                ),
              ),
            ),
          );
        }
      }
    }
    items.add(pw.SizedBox(height: 6 * fontScale));
  }

  return items;
}

pw.Widget _buildFooter(pw.Context context) => pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Text(
        'Página ${context.pageNumber} de ${context.pagesCount}',
        style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
      ),
    );

/// Desenha vetorialmente o papel da folha (cor de fundo, linhas pautadas,
/// grade ou pontilhado + linha de margem vermelha) com nitidez infinita.
pw.Widget _buildPaperBackground({
  required NotePageConfig config,
  required double width,
  required double height,
  required double scale,
}) {
  final bg = config.resolveBackground(const Color(0xFFFFFFFF));
  final isDark = config.isDarkBackground(const Color(0xFFFFFFFF));
  final guideColor =
      isDark ? const PdfColor.fromInt(0x33CBD5E1) : const PdfColor.fromInt(0xFFD6DEE8);
  final dotColor =
      isDark ? const PdfColor.fromInt(0x44CBD5E1) : const PdfColor.fromInt(0xFFBCC7D6);
  final marginColor =
      isDark ? const PdfColor.fromInt(0x66F87171) : const PdfColor.fromInt(0xFFFCA5A5);

  return pw.CustomPaint(
    size: PdfPoint(width, height),
    painter: (canvas, size) {
      // Fundo
      canvas
        ..setFillColor(_pdfColorFromUi(bg))
        ..drawRect(0, 0, size.x, size.y)
        ..fillPath();

      final step = config.lineSpacing * scale;
      if (config.paper == DrawingPaperStyle.lined && step > 1) {
        canvas
          ..setStrokeColor(guideColor)
          ..setLineWidth(0.6);
        final firstY = 120.0 * scale;
        for (var y = firstY; y < size.y - 8; y += step) {
          final pdfY = size.y - y;
          canvas
            ..drawLine(0, pdfY, size.x, pdfY)
            ..strokePath();
        }
        if (config.showMarginLine) {
          final marginX = 68.0 * scale;
          canvas
            ..setStrokeColor(marginColor)
            ..setLineWidth(0.9)
            ..drawLine(marginX, 0, marginX, size.y)
            ..strokePath();
        }
      } else if (config.paper == DrawingPaperStyle.grid && step > 1) {
        canvas
          ..setStrokeColor(guideColor)
          ..setLineWidth(0.5);
        for (var x = step; x < size.x; x += step) {
          canvas
            ..drawLine(x, 0, x, size.y)
            ..strokePath();
        }
        for (var y = step; y < size.y; y += step) {
          canvas
            ..drawLine(0, size.y - y, size.x, size.y - y)
            ..strokePath();
        }
      } else if (config.paper == DrawingPaperStyle.dotted && step > 1) {
        canvas.setFillColor(dotColor);
        final r = math.max(0.7, 1.3 * scale);
        for (var y = step; y < size.y; y += step) {
          for (var x = step; x < size.x; x += step) {
            canvas
              ..drawEllipse(x, size.y - y, r, r)
              ..fillPath();
          }
        }
      }
    },
  );
}

void _addVisualSheetPages(
  pw.Document pdf,
  ExportNote note,
  ExportSheet sheet,
  Map<String, pw.MemoryImage> images,
  Map<String, pw.MemoryImage> overlayImages,
  _PdfFonts fonts,
) {
  final cfg = sheet.pageConfig;
  final format = cfg.orientation == PageOrientation.landscape
      ? PdfPageFormat.a4.landscape
      : PdfPageFormat.a4;
  final isDark = cfg.isDarkBackground(const Color(0xFFFFFFFF));
  final textColor = _pdfColorFromUi(
    cfg.resolveForeground(const Color(0xFFFFFFFF)),
  );
  final mutedColor = _pdfColorFromUi(
    cfg.resolveMutedForeground(const Color(0xFFFFFFFF)),
  );

  // Calcula palco cobrindo a folha e eventuais desenhos fora das bordas.
  var minX = 0.0;
  var minY = 0.0;
  var maxX = cfg.pageWidth;
  var maxY = cfg.pageHeight;
  for (final d in sheet.floatingDrawings) {
    minX = math.min(minX, d.x - 16.0);
    minY = math.min(minY, d.y - 16.0);
    maxX = math.max(maxX, d.x + d.width + 16.0);
    maxY = math.max(maxY, d.y + d.height + 16.0);
  }
  final stageW = math.max(cfg.pageWidth, maxX - minX);
  final stageH = math.max(cfg.pageHeight, maxY - minY);
  final ox = -minX;
  final oy = -minY;

  const margin = 18.0;
  final availW = format.width - margin * 2;
  final availH = format.height - margin * 2;
  final scale = math.min(availW / stageW, availH / stageH);

  final scaledStageW = stageW * scale;
  final scaledStageH = stageH * scale;
  final sheetLeft = ox * scale;
  final sheetTop = oy * scale;
  final sheetW = cfg.pageWidth * scale;
  final sheetH = cfg.pageHeight * scale;
  final horizontalPad = (cfg.paper == DrawingPaperStyle.lined &&
          cfg.showMarginLine
      ? 82.0
      : 40.0) * scale;

  final headerLogicalH = sheet.pageIndex == 0
      ? (note.tags.isNotEmpty ? 72.0 : 52.0)
      : 36.0;
  final availableTextLogicalH = math.max(120.0, cfg.pageHeight - 36.0 - headerLogicalH);

  // Separa os blocos que cabem na 1ª folha visual dos que devem continuar em
  // páginas extras, evitando corte/overflow em notas longas.
  final firstPageBlocks = <ExportBlock>[];
  final overflowBlocks = <ExportBlock>[];
  var usedH = 0.0;
  for (final b in sheet.blocks) {
    final estH = _estimateBlockLogicalHeight(b, cfg.pageWidth - 114.0);
    if (overflowBlocks.isEmpty &&
        (firstPageBlocks.isEmpty || usedH + estH <= availableTextLogicalH)) {
      firstPageBlocks.add(b);
      usedH += estH;
    } else {
      overflowBlocks.add(b);
    }
  }

  final textBlocks = _buildBlockWidgets(
    firstPageBlocks,
    images,
    fonts,
    contentWidth: math.max(120.0, sheetW - horizontalPad - 32.0 * scale),
    isDark: isDark,
    textColor: textColor,
    mutedColor: mutedColor,
    fontScale: scale,
  );

  // Se o primeiro bloco sozinho for gigante (ex.: parágrafo com 180 linhas),
  // divide as linhas excedentes para continuação automática nas páginas extras.
  if (firstPageBlocks.length == 1 &&
      overflowBlocks.isEmpty &&
      usedH > availableTextLogicalH) {
    final giant = firstPageBlocks.single;
    if (giant.type == 'paragraph' && giant.row.plainText.contains('\n')) {
      final allLines = giant.row.plainText.split('\n');
      final maxLines =
          math.max(8, (availableTextLogicalH / 20.0).floor());
      if (allLines.length > maxLines) {
        final headText = allLines.take(maxLines).join('\n');
        final tailText = allLines.skip(maxLines).join('\n');
        textBlocks
          ..clear()
          ..addAll(
            _buildBlockWidgets(
              [
                ExportBlock.synthetic(
                  id: '${giant.row.id}-head',
                  type: 'paragraph',
                  attributes: {
                    'delta': [
                      {'insert': headText},
                    ],
                  },
                  plainText: headText,
                ),
              ],
              images,
              fonts,
              contentWidth:
                  math.max(120.0, sheetW - horizontalPad - 32.0 * scale),
              isDark: isDark,
              textColor: textColor,
              mutedColor: mutedColor,
              fontScale: scale,
            ),
          );
        overflowBlocks.add(
          ExportBlock.synthetic(
            id: '${giant.row.id}-tail',
            type: 'paragraph',
            attributes: {
              'delta': [
                {'insert': tailText},
              ],
            },
            plainText: tailText,
          ),
        );
      }
    }
  }

  pdf.addPage(
    pw.Page(
      pageFormat: format,
      margin: const pw.EdgeInsets.all(margin),
      build: (_) => pw.Center(
        child: pw.SizedBox(
          width: scaledStageW,
          height: scaledStageH,
          child: pw.Stack(
            children: [
              // Camada 1: Folha de papel vetorial
              pw.Positioned(
                left: sheetLeft,
                top: sheetTop,
                child: pw.SizedBox(
                  width: sheetW,
                  height: sheetH,
                  child: pw.Container(
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(
                        color: PdfColors.grey400,
                        width: 0.6,
                      ),
                    ),
                    child: _buildPaperBackground(
                      config: cfg,
                      width: sheetW,
                      height: sheetH,
                      scale: scale,
                    ),
                  ),
                ),
              ),
              // Camada 2: Texto rico formatado dentro das margens da folha
              pw.Positioned(
                left: sheetLeft + horizontalPad,
                top: sheetTop + 20.0 * scale,
                child: pw.SizedBox(
                  width: math.max(120.0, sheetW - horizontalPad - 32.0 * scale),
                  height: math.max(60.0, sheetH - 36.0 * scale),
                  child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    if (sheet.pageIndex == 0) ...[
                      pw.Text(
                        note.title,
                        overflow: pw.TextOverflow.span,
                        style: pw.TextStyle(
                          fontSize: 22.0 * scale,
                          fontWeight: pw.FontWeight.bold,
                          color: textColor,
                        ),
                      ),
                      if (note.tags.isNotEmpty) ...[
                        pw.SizedBox(height: 4 * scale),
                        pw.Text(
                          note.tags.map((t) => '#$t').join('  '),
                          style: pw.TextStyle(
                            fontSize: 10.0 * scale,
                            color: mutedColor,
                          ),
                        ),
                      ],
                      pw.SizedBox(height: 14 * scale),
                    ] else ...[
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text(
                            '${note.title} · Folha ${sheet.pageIndex + 1}',
                            style: pw.TextStyle(
                              fontSize: 10.5 * scale,
                              fontWeight: pw.FontWeight.bold,
                              color: mutedColor,
                            ),
                          ),
                          pw.Text(
                            '${sheet.pageIndex + 1} / ${note.sheets.length}',
                            style: pw.TextStyle(
                              fontSize: 10.0 * scale,
                              color: mutedColor,
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 12 * scale),
                    ],
                    ...textBlocks,
                  ],
                  ),
                ),
              ),
              // Camada 3: Imagens livres na posição e escala proporcionais
              for (final img in sheet.floatingImages)
                if (images[ExportNote.imageAssetKey(img.mediaId)]
                    case final pw.MemoryImage pdfImg)
                  pw.Positioned(
                    left: (img.x + ox) * scale,
                    top: (img.y + oy) * scale,
                    child: pw.SizedBox(
                      width: math.max(12.0, img.width * scale),
                      height: math.max(12.0, img.height * scale),
                      child: pw.Opacity(
                        opacity: img.opacity.clamp(0.1, 1.0),
                        child: pw.Transform.rotate(
                          angle: -img.rotation,
                          child: pw.Image(
                            pdfImg,
                            fit: pw.BoxFit.fill,
                          ),
                        ),
                      ),
                    ),
                  ),
              // Camada 4: Tinta sobre a folha com transparência real
              if (sheet.pageInkOverlayAsset case final String key)
                if ((overlayImages[key] ?? images[key])
                    case final pw.MemoryImage inkImg)
                  pw.Positioned(
                    left: sheetLeft,
                    top: sheetTop,
                    child: pw.SizedBox(
                      width: sheetW,
                      height: math.min(sheetH, sheet.pageInkHeight * scale),
                      child: pw.Image(
                        inkImg,
                        fit: pw.BoxFit.contain,
                        alignment: pw.Alignment.topLeft,
                      ),
                    ),
                  ),
              // Camada 5: Caixas de desenho livres na posição exata (w, h, borda, sombra)
              for (final drw in sheet.floatingDrawings)
                if (images[ExportNote.drawingAssetKey(drw.id)]
                    case final pw.MemoryImage drwImg)
                  pw.Positioned(
                    left: (drw.x + ox) * scale,
                    top: (drw.y + oy) * scale,
                    child: pw.Container(
                      width: math.max(16.0, drw.width * scale),
                      height: math.max(12.0, drw.height * scale),
                      decoration: pw.BoxDecoration(
                        borderRadius: pw.BorderRadius.all(
                          pw.Radius.circular(8 * scale),
                        ),
                        border: drw.hasBorder
                            ? pw.Border.all(
                                color: _pdfColorFromArgb(drw.borderColorArgb),
                                width: math.max(0.5, drw.borderWidth * scale),
                              )
                            : null,
                        boxShadow: drw.hasShadow
                            ? [
                                pw.BoxShadow(
                                  color: const PdfColor.fromInt(0x38000000),
                                  blurRadius: 10 * scale,
                                  offset: PdfPoint(0, -3 * scale),
                                ),
                              ]
                            : null,
                      ),
                      child: pw.ClipRRect(
                        horizontalRadius: 7 * scale,
                        verticalRadius: 7 * scale,
                        child: pw.Image(
                          drwImg,
                          fit: pw.BoxFit.fill,
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    ),
  );

  // Continuação em páginas extras caso o texto ultrapasse a altura da folha.
  if (overflowBlocks.isNotEmpty) {
    final bg = cfg.resolveBackground(const Color(0xFFFFFFFF));
    final overflowContentW = format.width - 88;
    final overflowWidgets = _buildBlockWidgets(
      overflowBlocks,
      images,
      fonts,
      contentWidth: overflowContentW,
      isDark: isDark,
      textColor: textColor,
      mutedColor: mutedColor,
      fontScale: 1.0,
    );
    pdf.addPage(
      pw.MultiPage(
        maxPages: 10000,
        pageTheme: pw.PageTheme(
          pageFormat: format,
          margin: const pw.EdgeInsets.all(44),
          buildBackground: (_) => pw.FullPage(
            ignoreMargins: true,
            child: pw.Container(color: _pdfColorFromUi(bg)),
          ),
        ),
        footer: _buildFooter,
        build: (_) => overflowWidgets,
      ),
    );
  }
}

double _estimateBlockLogicalHeight(ExportBlock b, double contentWidth) {
  if (b.asset != null) return 260.0;
  if (b.type == 'divider') return 22.0;
  if (b.type == 'code') {
    final lines = b.code.split('\n').length;
    return 44.0 + lines * 18.0;
  }
  final text = b.row.plainText;
  final charsPerLine = math.max(24, (contentWidth / 7.2).floor());
  var lines = 0;
  for (final line in text.split('\n')) {
    lines += math.max(1, (line.length / charsPerLine).ceil());
  }
  final lineH = b.heading > 0 ? (28.0 - b.heading * 2) : 21.0;
  return lines * lineH + 10.0;
}

List<pw.Widget> _buildCleanNoteWidgets(
  ExportNote note,
  _PdfFonts fonts,
  PdfPageFormat page,
) {
  final images =
      note.assets.map((k, bytes) => MapEntry(k, pw.MemoryImage(bytes)));
  final contentW = page.width - 88;
  final sheets = note.sheets.isNotEmpty
      ? note.sheets
      : [
          ExportSheet(
            pageIndex: 0,
            pageConfig: note.pageConfig,
            blocks: note.blocks,
          ),
        ];

  final items = <pw.Widget>[
    pw.Text(
      note.title,
      overflow: pw.TextOverflow.span,
      style: const pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
    ),
    if (note.tags.isNotEmpty) ...[
      pw.SizedBox(height: 4),
      pw.Text(
        note.tags.map((t) => '#$t').join('  '),
        style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
      ),
    ],
    pw.SizedBox(height: 12),
  ];

  for (var i = 0; i < sheets.length; i++) {
    final sheet = sheets[i];
    if (i > 0) {
      items.add(pw.NewPage());
      items.add(
        pw.Text(
          'Folha ${sheet.pageIndex + 1}',
          style: const pw.TextStyle(
            fontSize: 11,
            color: PdfColors.grey700,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      );
      items.add(pw.SizedBox(height: 8));
    }

    items.addAll(
      _buildBlockWidgets(
        sheet.blocks,
        images,
        fonts,
        contentWidth: contentW,
        isDark: false,
        textColor: PdfColors.black,
        mutedColor: PdfColors.grey700,
        fontScale: 1.0,
      ),
    );

    for (final img in sheet.floatingImages) {
      final pdfImg = images[ExportNote.imageAssetKey(img.mediaId)];
      if (pdfImg == null) continue;
      final factor =
          (img.width / math.max(1.0, sheet.pageConfig.pageWidth)).clamp(0.2, 1.0);
      final w = contentW * factor;
      final h = math.min(
        420.0,
        w * (pdfImg.height ?? 1) / math.max(1, pdfImg.width ?? 1),
      );
      items.add(
        pw.Align(
          alignment: pw.Alignment.center,
          child: pw.Image(pdfImg, width: w, height: h, fit: pw.BoxFit.contain),
        ),
      );
      if (img.caption.trim().isNotEmpty) {
        items.add(pw.SizedBox(height: 3));
        items.add(
          pw.Center(
            child: pw.Text(
              img.caption.trim(),
              style: const pw.TextStyle(
                fontSize: 9.5,
                fontStyle: pw.FontStyle.italic,
                color: PdfColors.grey700,
              ),
            ),
          ),
        );
      }
      items.add(pw.SizedBox(height: 8));
    }

    for (final drw in sheet.floatingDrawings) {
      final pdfImg = images[ExportNote.drawingAssetKey(drw.id)];
      if (pdfImg == null) continue;
      final factor =
          (drw.width / math.max(1.0, sheet.pageConfig.pageWidth)).clamp(0.25, 1.0);
      final w = contentW * factor;
      final h = math.min(380.0, w * drw.height / math.max(1.0, drw.width));
      items.add(
        pw.Align(
          alignment: pw.Alignment.center,
          child: pw.Container(
            width: w,
            height: h,
            decoration: drw.hasBorder
                ? pw.BoxDecoration(
                    border: pw.Border.all(
                      color: _pdfColorFromArgb(drw.borderColorArgb),
                      width: math.max(0.6, drw.borderWidth * 0.7),
                    ),
                  )
                : null,
            child: pw.Image(pdfImg, fit: pw.BoxFit.contain),
          ),
        ),
      );
      items.add(pw.SizedBox(height: 8));
    }

    if (sheet.pageInkStandaloneAsset case final String key) {
      if (images[key] case final pw.MemoryImage inkImg) {
        final h = math.min(
          520.0,
          contentW * (inkImg.height ?? 1) / math.max(1, inkImg.width ?? 1),
        );
        items.add(
          pw.Center(
            child: pw.Image(
              inkImg,
              width: contentW,
              height: h,
              fit: pw.BoxFit.contain,
            ),
          ),
        );
        items.add(pw.SizedBox(height: 8));
      }
    }
  }

  return items;
}

/// Exporta uma única nota para PDF (fiel à folha ou modo limpo econômico).
Future<ExportFile> exportPdf(
  ExportNote note, {
  PdfExportMode mode = PdfExportMode.visualSheet,
}) async {
  final fonts = await _PdfFonts.load();
  final pdf = pw.Document(title: note.title, theme: fonts.theme);
  final images =
      note.assets.map((k, bytes) => MapEntry(k, pw.MemoryImage(bytes)));
  final overlayImages =
      note.overlayAssets.map((k, bytes) => MapEntry(k, pw.MemoryImage(bytes)));

  if (mode == PdfExportMode.visualSheet && note.sheets.isNotEmpty) {
    for (final sheet in note.sheets) {
      _addVisualSheetPages(pdf, note, sheet, images, overlayImages, fonts);
    }
  } else {
    final page = note.pageConfig.orientation == PageOrientation.landscape
        ? PdfPageFormat.a4.landscape
        : PdfPageFormat.a4;
    final items = _buildCleanNoteWidgets(note, fonts, page);
    pdf.addPage(
      pw.MultiPage(
        pageFormat: page,
        margin: const pw.EdgeInsets.all(44),
        maxPages: 10000,
        footer: _buildFooter,
        build: (_) => items,
      ),
    );
  }

  return ExportFile('${note.fileStem}.pdf', await pdf.save());
}

/// Exporta uma matéria inteira para um único caderno PDF com capa, sumário e
/// todas as notas no modo escolhido.
Future<ExportFile> exportSubjectPdf(
  ExportSubject subject, {
  PdfExportMode mode = PdfExportMode.visualSheet,
}) async {
  final fonts = await _PdfFonts.load();
  const page = PdfPageFormat.a4;
  final pdf = pw.Document(title: subject.name, theme: fonts.theme);

  pdf.addPage(
    pw.MultiPage(
      pageFormat: page,
      margin: const pw.EdgeInsets.all(44),
      footer: _buildFooter,
      build: (_) => [
        pw.Text(
          subject.name,
          style: const pw.TextStyle(fontSize: 28, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6),
        pw.Text(
          '${subject.notes.length} ${subject.notes.length == 1 ? 'nota' : 'notas'}',
          style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 16),
        pw.Divider(),
        pw.SizedBox(height: 12),
        pw.Text(
          'Sumário',
          style: const pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        if (subject.notes.isEmpty)
          pw.Text(
            'Nenhuma nota cadastrada nesta matéria.',
            style: const pw.TextStyle(color: PdfColors.grey700),
          )
        else
          for (var i = 0; i < subject.notes.length; i++)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 4),
              child: pw.Text('${i + 1}. ${subject.notes[i].title}'),
            ),
      ],
    ),
  );

  for (final note in subject.notes) {
    if (mode == PdfExportMode.visualSheet && note.sheets.isNotEmpty) {
      final images =
          note.assets.map((k, bytes) => MapEntry(k, pw.MemoryImage(bytes)));
      final overlayImages = note.overlayAssets
          .map((k, bytes) => MapEntry(k, pw.MemoryImage(bytes)));
      for (final sheet in note.sheets) {
        _addVisualSheetPages(pdf, note, sheet, images, overlayImages, fonts);
      }
    } else {
      final items = _buildCleanNoteWidgets(note, fonts, page);
      pdf.addPage(
        pw.MultiPage(
          pageFormat: page,
          margin: const pw.EdgeInsets.all(44),
          maxPages: 10000,
          footer: _buildFooter,
          build: (_) => items,
        ),
      );
    }
  }

  return ExportFile('${subject.fileStem}.pdf', await pdf.save());
}
