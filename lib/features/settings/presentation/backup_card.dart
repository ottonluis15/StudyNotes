import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/di/providers.dart';
import '../../editor/application/note_images.dart';
import '../../notes/presentation/notes_providers.dart';
import '../application/local_backup.dart';
import 'settings_providers.dart';

enum _RestoreAction { cancel, backupFirst, replaceNow }

/// Cartão de backup e restauração completos em arquivo único `.studybackup`.
class BackupCard extends ConsumerStatefulWidget {
  const BackupCard({super.key, this.imagesDirectory});

  /// Diretório opcional de mídias (usado em testes para isolar do `path_provider`).
  final Future<Directory> Function()? imagesDirectory;

  @override
  ConsumerState<BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends ConsumerState<BackupCard> {
  bool _busy = false;
  String? _status;

  Future<bool> _save(LocalBackup backup) async {
    final temp = await Directory.systemTemp.createTemp('study-notes-backup-');
    try {
      final date = DateTime.now()
          .toIso8601String()
          .split('.')
          .first
          .replaceAll(':', '-');
      final name = 'study-notes-$date.studybackup';
      final file = File(p.join(temp.path, name));
      await backup.create(file);
      final pickerWrites =
          Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Salvar backup',
        fileName: name,
        bytes: pickerWrites ? await file.readAsBytes() : null,
      );
      if (path == null) return false;
      if (!pickerWrites) {
        // Grava ao lado do destino para que um erro de cópia preserve o backup anterior.
        final stage =
            await Directory(p.dirname(path)).createTemp('.study-backup-');
        try {
          final copy = await file.copy(p.join(stage.path, name));
          await copy.rename(path);
        } finally {
          if (await stage.exists()) await stage.delete(recursive: true);
        }
      }
      return true;
    } finally {
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  }

  Future<bool> _restore(LocalBackup backup) async {
    final picked = await FilePicker.platform
        .pickFiles(dialogTitle: 'Abrir backup do Study Notes');
    if (picked == null || !mounted) return false;
    final selected = picked.files.single;
    final path = selected.path;
    if (path == null) throw const FormatException('Arquivo indisponível.');

    final sourceFile = File(path);
    // Valida integridade, versão e esquema ANTES de solicitar confirmação.
    final summary = await backup.inspect(sourceFile);
    if (!mounted) return false;

    final action = await showDialog<_RestoreAction>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Substituir os dados atuais?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'O arquivo "${selected.name}" (${summary.formattedSize}) foi verificado e substituirá matérias, notas, tags, mídias e preferências deste dispositivo.',
            ),
            const SizedBox(height: 12),
            Text(
              'Conteúdo do backup:\n'
              '• ${summary.subjectsCount} ${summary.subjectsCount == 1 ? 'matéria' : 'matérias'}\n'
              '• ${summary.notesCount} ${summary.notesCount == 1 ? 'nota' : 'notas'}\n'
              '• ${summary.tagsCount} ${summary.tagsCount == 1 ? 'tag' : 'tags'}\n'
              '• ${summary.mediaAssetsCount} ${summary.mediaAssetsCount == 1 ? 'mídia' : 'mídias'} · '
              '${summary.drawingStrokesCount} ${summary.drawingStrokesCount == 1 ? 'traço' : 'traços'}',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, _RestoreAction.cancel),
            child: const Text('Cancelar'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, _RestoreAction.backupFirst),
            child: const Text('Fazer backup antes'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, _RestoreAction.replaceNow),
            child: const Text('Restaurar'),
          ),
        ],
      ),
    );
    if (action == null || action == _RestoreAction.cancel || !mounted) {
      return false;
    }

    if (action == _RestoreAction.backupFirst) {
      final savedSafety = await _save(backup);
      if (!savedSafety || !mounted) return false;
    }

    await backup.restore(sourceFile);
    if (mounted) {
      ref.invalidate(selectedNoteIdProvider);
      ref.invalidate(selectedSubjectIdProvider);
      ref.invalidate(workspaceSectionProvider);
      ref.invalidate(noteListTagFilterProvider);
      ref.invalidate(noteListQuickQueryProvider);
      ref.invalidate(themeModeProvider);
      ref.invalidate(editorFontSizeProvider);
    }
    return true;
  }

  Future<void> _run({required bool restoring}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    String? message;
    try {
      final db = ref.read(databaseProvider);
      await Future.wait(
        ref.read(editorSaveCallbacksProvider).toList().map((flush) => flush()),
      );
      if (!mounted) return;
      final images = widget.imagesDirectory != null
          ? NoteImages(db, directory: widget.imagesDirectory!)
          : NoteImages(db);
      final backup = LocalBackup(db, images);
      if (restoring) {
        if (await _restore(backup)) {
          message = 'Backup restaurado e índice de busca reconstruído.';
        }
      } else if (await _save(backup)) {
        message = 'Backup salvo com sucesso (.studybackup).';
      }
    } on FormatException catch (e) {
      message = e.message;
    } catch (e) {
      message = 'Falha ao ${restoring ? 'restaurar' : 'criar'} o backup. $e';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Guarde matérias, notas, tags, imagens, desenhos e preferências em um único arquivo .studybackup.',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _run(restoring: false),
                      icon: const Icon(Icons.save_alt),
                      label: const Text('Criar backup'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _run(restoring: true),
                      icon: const Icon(Icons.restore),
                      label: const Text('Restaurar backup'),
                    ),
                  ],
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(),
                  ),
                if (_status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(liveRegion: true, child: Text(_status!)),
                  ),
              ],
            ),
          ),
        ),
      );
}
