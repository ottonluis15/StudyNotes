import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/export/export_note.dart';
import 'package:study_notes/features/editor/export/markdown_export.dart';
import 'package:study_notes/features/editor/export/pdf_export.dart';
import 'package:study_notes/features/settings/application/local_backup.dart';
import 'package:study_notes/features/settings/presentation/backup_card.dart';

class _FakeBackupPicker extends FilePicker {
  _FakeBackupPicker(this.pickPath);

  final String pickPath;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    dynamic Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final file = File(pickPath);
    return FilePickerResult([
      PlatformFile(
        name: 'backup.studybackup',
        path: pickPath,
        size: await file.length(),
      ),
    ]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGOQd1gFRAwQCgAa3gQl/EwwKwAAAABJRU5ErkJggg==',
  );

  group('Exportação de matéria para PDF e Markdown (Etapa 4A)', () {
    late AppDatabase db;
    late Directory tempDir;
    late NoteImages images;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      tempDir = await Directory.systemTemp.createTemp('study-4a-export-');
      images = NoteImages(db, directory: () async => tempDir);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('exporta matéria completa para PDF e Markdown (.zip) ignorando lixeira', () async {
      final subject = await db.subjectDao.createSubject(
        name: 'Biologia Celular',
        colorHex: '#059669',
        iconKey: 'dna',
      );
      final n1 = await db.noteDao.createNote(
        subjectId: subject.id,
        title: 'Divisão Celular',
      );
      final n2 = await db.noteDao.createNote(
        subjectId: subject.id,
        title: 'Metabolismo',
      );
      final trashed = await db.noteDao.createNote(
        subjectId: subject.id,
        title: 'Rascunho apagado',
      );
      await db.noteDao.deleteNote(trashed);

      final tag = await db.tagAndSearchDao.createTag(
        name: 'ENEM',
        colorHex: '#2563EB',
      );
      await db.tagAndSearchDao.setNoteTags(noteId: n1, tagIds: {tag.id});

      final mediaId = await images.import(pngBytes, 'celula.png');
      final stroke = InkStroke('st1', 'pen', 0xff1d2535, 5, const [
        InkPoint(Offset(20, 20), 0.7, 0.2, 0.1),
        InkPoint(Offset(140, 90), 0.8, 0.3, 0.2),
      ]);

      final doc1 = Document(
        root: Node(
          type: PageBlockKeys.type,
          children: [
            paragraphNode(text: 'Fases da mitose e meiose.'),
            Node(
              type: 'study_image',
              attributes: {
                'mediaId': mediaId,
                'name': 'celula.png',
                'caption': 'Esquema de membrana plasmática',
              },
            ),
            Node(
              type: drawingNodeType,
              attributes: {
                'paper': DrawingPaperStyle.grid.key,
                'ink': [stroke.attributes],
              },
            ),
            Node(
              type: 'study_video',
              attributes: {
                'url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
                'bookmarks': [
                  {'seconds': 80, 'label': 'Prófase'},
                ],
              },
            ),
          ],
        ),
      );
      final mapped1 = DocumentMapper.toBlockWriteModels(doc1);
      await db.noteDao.saveNoteBlocks(
        noteId: n1,
        blocks: mapped1.blocks,
        previewText: mapped1.previewText,
      );

      final doc2 = Document(
        root: Node(
          type: PageBlockKeys.type,
          children: [
            paragraphNode(text: 'Respiração aeróbica e glicólise.'),
            Node(
              type: 'code',
              attributes: {'language': 'texto', 'code': 'C6H12O6 + 6O2 -> 6CO2 + 6H2O'},
            ),
          ],
        ),
      );
      final mapped2 = DocumentMapper.toBlockWriteModels(doc2);
      await db.noteDao.saveNoteBlocks(
        noteId: n2,
        blocks: mapped2.blocks,
        previewText: mapped2.previewText,
      );

      final snapshot = await ExportSubject.load(db, images, subject.id);
      expect(snapshot.notes.length, 2);

      // Exportação Markdown (.zip) com README.md, notas numeradas e pasta media/.
      final mdZip = exportSubjectMarkdown(snapshot);
      expect(mdZip.name, 'Biologia Celular.zip');
      final archive = ZipDecoder().decodeBytes(mdZip.bytes);
      final readme = utf8.decode(archive.findFile('README.md')!.content);
      expect(readme, contains('Divisão Celular'));
      expect(readme, contains('Metabolismo'));
      expect(readme, isNot(contains('Rascunho apagado')));

      final note1Entry = archive.files.firstWhere(
        (f) => f.name.endsWith('Divisão Celular.md'),
      );
      final note1Md = utf8.decode(note1Entry.content);
      expect(note1Md, contains('Tags: #ENEM'));
      expect(note1Md, contains('Esquema de membrana plasmática'));
      expect(note1Md, contains('01:20 — Prófase'));
      expect(
        archive.files.where((f) => f.name.startsWith('media/')).length,
        2,
      );

      // Exportação PDF unificada com capa, sumário, imagens e desenhos.
      final pdf = await exportSubjectPdf(snapshot);
      expect(pdf.name, 'Biologia Celular.pdf');
      final rawPdf = latin1.decode(pdf.bytes);
      expect(rawPdf, startsWith('%PDF-'));
      expect(
        RegExp(r'/Type\s*/Page\b').allMatches(rawPdf).length,
        greaterThanOrEqualTo(3),
      );
      expect(rawPdf, contains('/Subtype/Image'));
    });
  });

  group('Backup e restauração (.studybackup) com inspeção e retrocompatibilidade (Etapa 4A)', () {
    late Directory dir;
    late AppDatabase source;
    late AppDatabase target;
    late NoteImages srcImages;
    late NoteImages dstImages;
    late File backupFile;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('study-4a-backup-');
      source = AppDatabase(NativeDatabase.memory());
      target = AppDatabase(NativeDatabase.memory());
      srcImages = NoteImages(
        source,
        directory: () async => Directory('${dir.path}/src'),
      );
      dstImages = NoteImages(
        target,
        directory: () async => Directory('${dir.path}/dst'),
      );
      backupFile = File('${dir.path}/dados.studybackup');
    });

    tearDown(() async {
      await source.close();
      await target.close();
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('inspect valida integridade, retorna resumo e aceita backup sem coluna nullable v1', () async {
      final subj = await source.subjectDao.createSubject(
        name: 'Química',
        colorHex: '#7C3AED',
        iconKey: 'flask',
      );
      final noteId = await source.noteDao.createNote(
        subjectId: subj.id,
        title: 'Estequiometria',
      );
      final tag = await source.tagAndSearchDao.createTag(
        name: 'Prova',
        colorHex: '#DC2626',
      );
      await source.tagAndSearchDao.setNoteTags(noteId: noteId, tagIds: {tag.id});
      final mediaId = await srcImages.import(pngBytes, 'tabela.png');
      final stroke = InkStroke('s1', 'pen', 0xff1d2535, 4, const [
        InkPoint(Offset(10, 10), 0.5, 0.1, 0.0),
      ]);
      final mapped = DocumentMapper.toBlockWriteModels(
        Document(
          root: Node(
            type: PageBlockKeys.type,
            children: [
              Node(
                type: 'study_image',
                attributes: {'mediaId': mediaId, 'name': 'tabela.png'},
              ),
              Node(
                type: drawingNodeType,
                attributes: {'ink': [stroke.attributes]},
              ),
            ],
          ),
        ),
      );
      await source.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: mapped.blocks,
        previewText: mapped.previewText,
      );

      final exporter = LocalBackup(source, srcImages);
      final importer = LocalBackup(target, dstImages);
      await exporter.create(backupFile);

      final summary = await importer.inspect(backupFile);
      expect(summary.subjectsCount, 1);
      expect(summary.notesCount, 1);
      expect(summary.tagsCount, 1);
      expect(summary.mediaAssetsCount, 1);
      expect(summary.drawingStrokesCount, 1);
      expect(summary.fileBytes, greaterThan(0));

      // Simula um backup v1 (sem a coluna nullable delete_batch_id em subjects e notes).
      final v1File = File('${dir.path}/legacy-v1.studybackup');
      await _rewriteWithoutColumn(backupFile, v1File, 'delete_batch_id');
      final v1Summary = await importer.inspect(v1File);
      expect(v1Summary.subjectsCount, 1);
      expect(v1Summary.notesCount, 1);

      await importer.restore(v1File);
      final restoredSubjects = await target.select(target.subjectsTable).get();
      expect(restoredSubjects.single.name, 'Química');
      expect(restoredSubjects.single.deleteBatchId, isNull);
    });

    testWidgets('BackupCard inspeciona arquivo, exibe resumo e oferece backup preventivo', (tester) async {
      await tester.runAsync(() async {
        final subj = await source.subjectDao.createSubject(
          name: 'História',
          colorHex: '#EA580C',
          iconKey: 'book',
        );
        await source.noteDao.createNote(subjectId: subj.id, title: 'Império');
        await LocalBackup(source, srcImages).create(backupFile);
      });

      FilePicker? previousPicker;
      try {
        previousPicker = FilePicker.platform;
      } catch (_) {}
      addTearDown(() {
        if (previousPicker != null) {
          FilePicker.platform = previousPicker;
        }
      });
      FilePicker.platform = _FakeBackupPicker(backupFile.path);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(target)],
          child: MaterialApp(
            home: Scaffold(
              body: BackupCard(
                imagesDirectory: () async => Directory('${dir.path}/dst'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Restaurar backup'));
      await _pumpUntilFound(tester, find.text('Substituir os dados atuais?'));

      expect(find.text('Substituir os dados atuais?'), findsOneWidget);
      expect(find.textContaining('1 matéria'), findsOneWidget);
      expect(find.text('Fazer backup antes'), findsOneWidget);

      await tester.tap(find.text('Restaurar'));
      await _pumpUntilFound(
        tester,
        find.text('Backup restaurado e índice de busca reconstruído.'),
      );

      expect(
        find.text('Backup restaurado e índice de busca reconstruído.'),
        findsOneWidget,
      );
      final restored = await tester.runAsync(
        () => target.select(target.subjectsTable).get(),
      );
      expect(restored!.single.name, 'História');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
  }
}

/// Reescreve um `.studybackup` removendo uma coluna opcional para simular schema v1.
Future<void> _rewriteWithoutColumn(
  File source,
  File dest,
  String dropCol,
) async {
  final raw = await source.readAsBytes();
  final magic = ascii.encode('StudyNotes Backup v1\n');
  final end = raw.length - 32;
  var pos = magic.length;
  final out = BytesBuilder()..add(magic);

  List<dynamic> readRec() {
    final len = ByteData.sublistView(raw, pos, pos + 4).getUint32(0);
    pos += 4;
    final rec = jsonDecode(utf8.decode(raw.sublist(pos, pos + len))) as List;
    pos += len;
    return rec;
  }

  void writeRec(Object value) {
    final b = utf8.encode(jsonEncode(value));
    final sz = ByteData(4)..setUint32(0, b.length);
    out.add(sz.buffer.asUint8List());
    out.add(b);
  }

  while (pos < end) {
    final header = readRec();
    final table = header[0] as String;
    final count = header[1] as int;
    final cols = List<String>.from(header[2] as List);
    final dropIdx = cols.indexOf(dropCol);
    final nextCols = dropIdx >= 0 ? ([...cols]..removeAt(dropIdx)) : cols;
    writeRec([table, count, nextCols]);
    for (var i = 0; i < count; i++) {
      final row = readRec();
      if (dropIdx >= 0) row.removeAt(dropIdx);
      writeRec(row);
      if (table == 'media_assets') {
        final sizeIdx = nextCols.indexOf('byte_size');
        final byteSize = row[sizeIdx] as int;
        out.add(raw.sublist(pos, pos + byteSize));
        pos += byteSize;
      }
    }
  }

  final payload = out.toBytes();
  final digest = sha256.convert(payload).bytes;
  await dest.writeAsBytes([...payload, ...digest], flush: true);
}
