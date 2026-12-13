import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/di/providers.dart';
import '../../subjects/domain/subject_entity.dart';
import '../application/note_images.dart';
import 'export_note.dart';
import 'markdown_export.dart';
import 'pdf_export.dart';

/// Salva um [ExportFile] via seletor nativo em todas as plataformas, gravando
/// atomicamente em disco no Windows e Linux (onde `FilePicker.saveFile` retorna
/// apenas o caminho escolhido).
Future<String?> saveExportFile(
  ExportFile file, {
  String dialogTitle = 'Salvar arquivo exportado',
}) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: dialogTitle,
    fileName: file.name,
    bytes: file.bytes,
  );
  if (path == null) return null;

  final pickerWrites = Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
  if (!pickerWrites) {
    final parent = Directory(p.dirname(path));
    await parent.create(recursive: true);
    final stage = await parent.createTemp('.study-export-');
    try {
      final staged = File(p.join(stage.path, file.name));
      await staged.writeAsBytes(file.bytes, flush: true);
      await staged.rename(path);
    } finally {
      if (await stage.exists()) await stage.delete(recursive: true);
    }
  }
  return path;
}

/// Exporta uma matéria completa para PDF ou Markdown, garantindo gravação prévia
/// das edições pendentes em editores abertos.
Future<void> exportSubjectWithPicker(
  BuildContext context,
  WidgetRef ref, {
  required SubjectEntity subject,
  required ExportFormat format,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await Future.wait(
      ref.read(editorSaveCallbacksProvider).toList().map((flush) => flush()),
    );
    final db = ref.read(databaseProvider);
    final snapshot = await ExportSubject.load(db, NoteImages(db), subject.id);
    if (snapshot.notes.isEmpty) {
      if (context.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'A matéria "${subject.name}" ainda não possui notas para exportar.',
            ),
          ),
        );
      }
      return;
    }

    final file = format == ExportFormat.pdf
        ? await exportSubjectPdf(snapshot)
        : exportSubjectMarkdown(snapshot);
    if (!context.mounted) return;
    final savedPath = await saveExportFile(
      file,
      dialogTitle: 'Exportar matéria "${subject.name}"',
    );
    if (savedPath != null && context.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Matéria "${subject.name}" exportada (${file.name}).',
          ),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text('Falha ao exportar a matéria: $e')),
      );
    }
  }
}

/// Exporta uma única nota para PDF ou Markdown usando o seletor nativo.
Future<void> exportNoteWithPicker(
  BuildContext context,
  WidgetRef ref, {
  required String noteId,
  required ExportFormat format,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await Future.wait(
      ref.read(editorSaveCallbacksProvider).toList().map((flush) => flush()),
    );
    final db = ref.read(databaseProvider);
    final snapshot = await ExportNote.load(db, NoteImages(db), noteId);
    final file = format == ExportFormat.pdf
        ? await exportPdf(snapshot)
        : exportMarkdown(snapshot);
    if (!context.mounted) return;
    final savedPath = await saveExportFile(
      file,
      dialogTitle: 'Salvar nota exportada',
    );
    if (savedPath != null && context.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text('Nota exportada (${file.name}).')),
      );
    }
  } catch (e) {
    if (context.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text('Falha ao exportar a nota: $e')),
      );
    }
  }
}
