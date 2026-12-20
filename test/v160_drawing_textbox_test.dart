import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/data/repositories/local_search_repository.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/export/export_note.dart';
import 'package:study_notes/features/editor/export/pdf_export.dart';
import 'package:study_notes/features/editor/presentation/drawing/drawing_pad.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('v1.6.0 — Caixas de texto dentro do Inserir desenho', () {
    testWidgets(
      'Desktop: cria, formata, arrasta, redimensiona, duplica e exclui caixa de texto',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var boxes = <DrawingTextBox>[];

        await tester.pumpWidget(
          MaterialApp(
            home: DrawingPad(
              initial: const [],
              initialTextBoxes: boxes,
              onChanged: (_) {},
              onTextBoxesChanged: (next) => boxes = next,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Cria nova caixa de texto
        await tester.tap(find.byTooltip('Adicionar caixa de texto'));
        await tester.pumpAndSettle();
        expect(find.text('Nova caixa de texto'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('drawing-textbox-input')),
          'Teorema de Gauss',
        );
        await tester.tap(find.text('Negrito'));
        await tester.tap(find.text('Creme'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('drawing-textbox-save')));
        await tester.pumpAndSettle();

        expect(boxes.length, 1);
        final created = boxes.single;
        expect(created.text, 'Teorema de Gauss');
        expect(created.bold, isTrue);
        expect(created.backgroundArgb, 0xF2FEF9C3);
        expect(created.fontSize, 24.0);

        // Aumenta fonte pela barrinha flutuante
        await tester.tap(find.byTooltip('Aumentar fonte'));
        await tester.pumpAndSettle();
        expect(boxes.single.fontSize, 26.0);

        // Move a caixa arrastando
        final origX = boxes.single.x;
        final origY = boxes.single.y;
        await tester.drag(
          find.byKey(ValueKey('drawing-textbox-${created.id}')),
          const Offset(80, 50),
        );
        await tester.pumpAndSettle();
        expect(boxes.single.x, greaterThan(origX + 40));
        expect(boxes.single.y, greaterThan(origY + 25));

        // Redimensiona a largura pela alça direita
        final origW = boxes.single.width;
        await tester.drag(
          find.byKey(ValueKey('drawing-textbox-resize-${created.id}')),
          const Offset(60, 0),
        );
        await tester.pumpAndSettle();
        expect(boxes.single.width, greaterThan(origW + 30));

        // Duplica a caixa
        await tester.tap(find.byTooltip('Duplicar texto'));
        await tester.pumpAndSettle();
        expect(boxes.length, 2);

        // Exclui a cópia selecionada
        await tester.tap(find.byTooltip('Excluir texto'));
        await tester.pumpAndSettle();
        expect(boxes.length, 1);
      },
    );

    testWidgets(
      'Mobile (360×740): adiciona e edita caixa de texto via BottomSheet sem overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var boxes = <DrawingTextBox>[];

        await tester.pumpWidget(
          MaterialApp(
            home: DrawingPad(
              initial: const [],
              initialDrawWithFinger: true,
              onChanged: (_) {},
              onTextBoxesChanged: (next) => boxes = next,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Adicionar caixa de texto'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const ValueKey('drawing-textbox-input')),
          'Legenda celular',
        );
        await tester.tap(find.byKey(const ValueKey('drawing-textbox-save')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(boxes.length, 1);
        expect(boxes.single.text, 'Legenda celular');

        // Edita pela barrinha flutuante
        await tester.tap(find.byTooltip('Editar texto'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('drawing-textbox-input')),
          'Legenda atualizada',
        );
        await tester.tap(find.byKey(const ValueKey('drawing-textbox-save')));
        await tester.pumpAndSettle();
        expect(boxes.single.text, 'Legenda atualizada');
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'Persiste textBoxes no SQLite, indexa no FTS5 e exporta PDF sem erro',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final dir = await Directory.systemTemp.createTemp('study-v160-tb');
        addTearDown(() async {
          await db.close();
          if (await dir.exists()) await dir.delete(recursive: true);
        });

        final images = NoteImages(db, directory: () async => dir);
        final searchRepo = LocalSearchRepository(db.tagAndSearchDao);
        final subj = await db.subjectDao.createSubject(
          name: 'Física',
          colorHex: '#2563EB',
          iconKey: 'book',
        );
        final noteId = await db.noteDao.createNote(
          subjectId: subj.id,
          title: 'Eletromagnetismo',
        );

        const canvas = NoteCanvasDocumentState(
          configBlockId: 'cfg-tb',
          inkBlockId: 'ink-tb',
          floatingDrawings: [
            FloatingDrawingItem(
              id: 'drw-tb-1',
              x: 40,
              y: 120,
              width: 360,
              height: 260,
              paper: DrawingPaperStyle.dotted,
              backgroundColorArgb: 0xFF181C24,
              textBoxes: [
                DrawingTextBox(
                  id: 'tb-1',
                  text: 'Equações de Maxwell',
                  x: 100,
                  y: 140,
                  width: 320,
                  fontSize: 28,
                  colorArgb: 0xFFFFFFFF,
                  bold: true,
                  italic: true,
                  backgroundArgb: 0xDD1E293B,
                ),
              ],
            ),
          ],
        );

        final mapped = DocumentMapper.toBlockWriteModels(
          Document.blank(withInitialText: true),
          canvas: canvas,
        );
        await db.noteDao.saveNoteBlocks(
          noteId: noteId,
          blocks: mapped.blocks,
          previewText: mapped.previewText,
        );

        // Restaura fielmente do SQLite
        final restored = DocumentMapper.extractCanvasState(
          await db.noteDao.getBlocksForNote(noteId),
        );
        expect(restored.floatingDrawings.single.textBoxes.length, 1);
        final tb = restored.floatingDrawings.single.textBoxes.single;
        expect(tb.text, 'Equações de Maxwell');
        expect(tb.bold, isTrue);
        expect(tb.italic, isTrue);
        expect(tb.fontSize, 28);
        expect(tb.backgroundArgb, 0xDD1E293B);

        // Busca global FTS5 encontra texto escrito dentro do desenho (sem acento)
        final hits = await searchRepo.searchNotes(query: 'equacoes maxwell');
        expect(hits.any((r) => r.noteId == noteId), isTrue);

        // Exporta nota com desenho contendo caixa de texto para PDF
        final exported = await ExportNote.load(db, images, noteId);
        expect(exported.assets.isNotEmpty, isTrue);
        final pdf = await exportPdf(exported);
        expect(pdf.bytes.length, greaterThan(100));
      },
    );
  });
}
