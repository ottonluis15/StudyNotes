import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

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

pw.TextSpan _span(Map op, pw.Font mono) {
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
      color: url == null ? null : PdfColors.blue800,
      decoration: pw.TextDecoration.combine([
        if (a['underline'] == true || url != null) pw.TextDecoration.underline,
        if (a['strikethrough'] == true) pw.TextDecoration.lineThrough,
      ]),
    ),
  );
}

List<pw.Widget> _buildNoteWidgets(
  ExportNote note,
  _PdfFonts fonts,
  PdfPageFormat page,
) {
  final images =
      note.assets.map((k, bytes) => MapEntry(k, pw.MemoryImage(bytes)));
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

  for (final b in note.blocks) {
    final asset = b.asset;
    if (asset != null) {
      final image = images[asset];
      if (image == null) continue;
      final factor = b.type == 'canvas_image'
          ? (((b.attributes['w'] as num?)?.toDouble() ?? 340.0) / 860.0)
              .clamp(0.2, 1.0)
              .toDouble()
          : (b.attributes['width'] as num? ?? 1).clamp(0.1, 1).toDouble();
      final width = (page.width - 88) * factor;
      final height = math.min(460.0, width * image.height! / image.width!);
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
        items.add(pw.SizedBox(height: 3));
        items.add(
          pw.Align(
            alignment: align,
            child: pw.Text(
              b.caption,
              style: const pw.TextStyle(
                fontSize: 9.5,
                fontStyle: pw.FontStyle.italic,
                color: PdfColors.grey700,
              ),
            ),
          ),
        );
      }
    } else if (b.type == 'page_sheet') {
      final pageNum = ((b.attributes['pageIndex'] as num?)?.toInt() ?? 1) + 1;
      items.add(pw.NewPage());
      items.add(
        pw.Text(
          'Folha $pageNum',
          style: const pw.TextStyle(
            fontSize: 10,
            color: PdfColors.grey600,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      );
      items.add(pw.SizedBox(height: 6));
      final text = b.row.plainText.trim();
      if (text.isNotEmpty) {
        for (final line in text.split('\n')) {
          if (line.trim().isEmpty) continue;
          items.add(
            pw.Text(
              line,
              style: const pw.TextStyle(fontSize: 11.5, lineSpacing: 2.5),
            ),
          );
          items.add(pw.SizedBox(height: 4));
        }
      }
    } else if (b.type == 'divider') {
      items.add(pw.Divider());
    } else if (b.type == 'code') {
      final lang = (b.attributes['language'] as String? ?? '').trim();
      items.add(
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(
            color: PdfColors.grey100,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            border: pw.Border.all(color: PdfColors.grey300),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              if (lang.isNotEmpty) ...[
                pw.Text(
                  lang,
                  style: pw.TextStyle(
                    font: fonts.mono,
                    fontSize: 8.5,
                    color: PdfColors.grey700,
                  ),
                ),
                pw.SizedBox(height: 4),
              ],
              pw.Text(
                b.code,
                style: pw.TextStyle(font: fonts.mono, fontSize: 10),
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
        pw.TextSpan(text: '${'    ' * b.depth}$prefix'),
      ];
      if (b.type == 'video') {
        spans.add(
          pw.TextSpan(
            text: b.url,
            annotation: pw.AnnotationUrl(b.url),
            style: const pw.TextStyle(
              color: PdfColors.blue800,
              decoration: pw.TextDecoration.underline,
            ),
          ),
        );
      } else if (b.runs.isEmpty) {
        spans.add(pw.TextSpan(text: b.row.plainText));
      } else {
        spans.addAll(b.runs.map((op) => _span(op, fonts.mono)));
      }
      items.add(
        pw.RichText(
          overflow: pw.TextOverflow.span,
          text: pw.TextSpan(
            style: pw.TextStyle(
              fontSize: b.heading > 0 ? 22.0 - b.heading * 2 : 12,
              fontWeight: b.heading > 0 ? pw.FontWeight.bold : null,
              fontStyle: b.type == 'quote' ? pw.FontStyle.italic : null,
            ),
            children: spans,
          ),
        ),
      );
      if (b.type == 'video' && b.videoBookmarks.isNotEmpty) {
        for (final mark in b.videoBookmarks) {
          items.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 14, top: 2),
              child: pw.Text(
                '• ${mark.formattedTime} — ${mark.label}',
                style: const pw.TextStyle(
                  fontSize: 10,
                  color: PdfColors.grey800,
                ),
              ),
            ),
          );
        }
      }
    }
    items.add(pw.SizedBox(height: 6));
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

/// Exporta uma única nota para PDF paginado (A4 retrato ou paisagem),
/// incluindo imagens e desenhos.
Future<ExportFile> exportPdf(ExportNote note) async {
  final fonts = await _PdfFonts.load();
  final page = note.pageConfig.orientation == PageOrientation.landscape
      ? PdfPageFormat.a4.landscape
      : PdfPageFormat.a4;
  final pdf = pw.Document(title: note.title, theme: fonts.theme);
  final items = _buildNoteWidgets(note, fonts, page);
  pdf.addPage(
    pw.MultiPage(
      pageFormat: page,
      margin: const pw.EdgeInsets.all(44),
      maxPages: 10000,
      footer: _buildFooter,
      build: (_) => items,
    ),
  );
  return ExportFile('${note.fileStem}.pdf', await pdf.save());
}

/// Exporta uma matéria inteira para um único caderno PDF com capa, sumário e
/// todas as notas (textos, imagens, vídeos com timestamps e desenhos).
Future<ExportFile> exportSubjectPdf(ExportSubject subject) async {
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
    final items = _buildNoteWidgets(note, fonts, page);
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

  return ExportFile('${subject.fileStem}.pdf', await pdf.save());
}
