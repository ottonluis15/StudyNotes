import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'export_note.dart';

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAllMapped(RegExp(r'[\\*_~\x60\[\]#!>|+-]'), (m) => '\\${m[0]!}')
    .replaceAllMapped(
      RegExp(r'^(\d+)\.', multiLine: true),
      (m) => '${m[1]}\\.',
    );

String _ticks(String text, int minimum) {
  var n = minimum;
  for (final m in RegExp(r'\x60+').allMatches(text)) {
    if (m[0]!.length >= n) n = m[0]!.length + 1;
  }
  return String.fromCharCode(96) * n;
}

String _run(Map op) {
  final value = op['insert'];
  if (value is! String) return '';
  final a = op['attributes'] as Map? ?? {};
  var text = _escape(value);
  if (a['code'] == true) {
    final fence = _ticks(value, 1);
    text = '$fence $value $fence';
  }
  if (a['bold'] == true) text = '**$text**';
  if (a['italic'] == true) text = '*$text*';
  if (a['underline'] == true) text = '<u>$text</u>';
  if (a['strikethrough'] == true) text = '~~$text~~';
  if (a['href'] case final String url) text = '[$text](<${_url(url)}>)';
  return text;
}

String _url(String url) => url
    .replaceAll(' ', '%20')
    .replaceAll('<', '%3C')
    .replaceAll('>', '%3E')
    .replaceAll('\n', '%0A');

void _writeBlockListMarkdown(
  StringBuffer md,
  List<ExportBlock> blocks,
  ExportNote note,
) {
  for (final b in blocks) {
    var text =
        b.runs.isEmpty ? _escape(b.row.plainText) : b.runs.map(_run).join();
    if (b.heading > 0) {
      text = '${'#' * (b.heading + 1)} $text';
    } else {
      switch (b.type) {
        case 'divider':
          text = '---';
        case 'code':
          final fence = _ticks(b.code, 3);
          final lang = (b.attributes['language'] as String? ?? '')
              .replaceAll(RegExp('[^a-zA-Z0-9_+-]'), '');
          text = '$fence$lang\n${b.code}\n$fence';
        case 'bullet_list':
          text = '- ${text.replaceAll('\n', '\n  ')}';
        case 'numbered_list':
          text = '${b.number}. ${text.replaceAll('\n', '\n    ')}';
        case 'checklist':
          text =
              '- [${b.checked ? 'x' : ' '}] ${text.replaceAll('\n', '\n  ')}';
        case 'quote':
          text = text.split('\n').map((line) => '> $line').join('\n');
        case 'video':
          final lines = <String>['[Vídeo](<${_url(b.url)}>)'];
          for (final mark in b.videoBookmarks) {
            lines.add('  - ${mark.formattedTime} — ${_escape(mark.label)}');
          }
          text = lines.join('\n');
        case 'image':
        case 'canvas_image':
        case 'drawing':
        case 'canvas_drawing':
        case 'page_ink':
          if (!note.assets.containsKey(b.asset)) {
            text = '';
            break;
          }
          final label = b.attributes['name'] as String? ??
              (b.type == 'drawing' ||
                      b.type == 'canvas_drawing' ||
                      b.type == 'page_ink'
                  ? 'Desenho'
                  : 'Imagem');
          final caption = b.caption;
          text = caption.isEmpty
              ? '![${_escape(label)}](${b.asset})'
              : '![${_escape(label)}](${b.asset})\n*${_escape(caption)}*';
      }
    }
    if (text.isEmpty) continue;
    for (final line in text.split('\n')) {
      md.writeln(b.indent + line);
    }
    md.writeln();
  }
}

String _renderNoteMarkdown(ExportNote note) {
  final md = StringBuffer('# ${_escape(note.title)}\n\n');
  if (note.tags.isNotEmpty) {
    md.writeln(
      'Tags: ${note.tags.map((t) => '#${_escape(t)}').join(', ')}\n',
    );
  }
  final sheets = note.sheets.isNotEmpty
      ? note.sheets
      : [
          ExportSheet(
            pageIndex: 0,
            pageConfig: note.pageConfig,
            blocks: note.blocks,
          ),
        ];

  for (var i = 0; i < sheets.length; i++) {
    final sheet = sheets[i];
    if (i > 0) {
      md.writeln('---\n\n## Folha ${sheet.pageIndex + 1}\n');
    }
    _writeBlockListMarkdown(md, sheet.blocks, note);

    for (final img in sheet.floatingImages) {
      final key = ExportNote.imageAssetKey(img.mediaId);
      if (!note.assets.containsKey(key)) continue;
      final label = img.name.trim().isEmpty ? 'Imagem' : img.name.trim();
      final caption = img.caption.trim();
      md.writeln(
        caption.isEmpty
            ? '![${_escape(label)}]($key)\n'
            : '![${_escape(label)}]($key)\n*${_escape(caption)}*\n',
      );
    }

    for (final drw in sheet.floatingDrawings) {
      final key = ExportNote.drawingAssetKey(drw.id);
      if (!note.assets.containsKey(key)) continue;
      md.writeln('![Desenho]($key)\n');
      for (final tb in drw.textBoxes) {
        if (tb.text.trim().isNotEmpty) {
          md.writeln('> ${_escape(tb.text.trim())}\n');
        }
      }
    }

    if (sheet.pageInkStandaloneAsset case final String key) {
      if (note.assets.containsKey(key)) {
        md.writeln('![Anotações à mão]($key)\n');
      }
    }
  }
  return md.toString();
}

/// Exporta uma única nota para Markdown (`.md` puro quando sem mídia ou `.zip`
/// portátil acompanhado de `media/*.png`).
ExportFile exportMarkdown(ExportNote note) {
  final bytes = Uint8List.fromList(utf8.encode(_renderNoteMarkdown(note)));
  final filename = '${note.fileStem}.md';
  if (note.assets.isEmpty) return ExportFile(filename, bytes);

  final archive = Archive()..addFile(ArchiveFile.bytes(filename, bytes));
  for (final item in note.assets.entries) {
    archive.addFile(ArchiveFile.bytes(item.key, item.value));
  }
  return ExportFile(
    '${note.fileStem}.zip',
    Uint8List.fromList(ZipEncoder().encode(archive)),
  );
}

/// Exporta uma matéria inteira como pacote Markdown (`.zip`) contendo `README.md`
/// com sumário, um arquivo `.md` numerado por nota e a pasta compartilhada `media/`.
ExportFile exportSubjectMarkdown(ExportSubject subject) {
  final archive = Archive();
  final sharedAssets = <String, Uint8List>{};
  final index = StringBuffer('# ${_escape(subject.name)}\n\n');

  if (subject.notes.isEmpty) {
    index.writeln('Nenhuma nota cadastrada nesta matéria.');
  } else {
    index.writeln('## Notas (${subject.notes.length})\n');
    for (var i = 0; i < subject.notes.length; i++) {
      final note = subject.notes[i];
      final prefix = (i + 1).toString().padLeft(2, '0');
      final fileName = '$prefix-${note.fileStem}.md';
      final tagsSuffix = note.tags.isEmpty
          ? ''
          : ' (${note.tags.map((t) => '#${_escape(t)}').join(', ')})';
      index.writeln('- [${_escape(note.title)}](<${_url(fileName)}>)$tagsSuffix');

      final noteBytes =
          Uint8List.fromList(utf8.encode(_renderNoteMarkdown(note)));
      archive.addFile(ArchiveFile.bytes(fileName, noteBytes));
      for (final asset in note.assets.entries) {
        sharedAssets.putIfAbsent(asset.key, () => asset.value);
      }
    }
  }

  archive.addFile(
    ArchiveFile.bytes(
      'README.md',
      Uint8List.fromList(utf8.encode(index.toString())),
    ),
  );
  for (final asset in sharedAssets.entries) {
    archive.addFile(ArchiveFile.bytes(asset.key, asset.value));
  }

  return ExportFile(
    '${subject.fileStem}.zip',
    Uint8List.fromList(ZipEncoder().encode(archive)),
  );
}
