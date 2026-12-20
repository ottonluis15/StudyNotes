import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  group('v1.6.0 — Caixas de texto inline dentro do Inserir desenho', () {
    testWidgets(
      'Desktop: cria e edita inline (sem modal), formata, não dispara atalhos, arrasta, redimensiona, duplica e exclui',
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

        // Cria nova caixa de texto — entra em edição inline direto, sem Dialog/BottomSheet
        await tester.tap(find.byTooltip('Adicionar caixa de texto'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is TextField &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>)
                    .value
                    .startsWith('drawing-textbox-inline-input-'),
          ),
          findsOneWidget,
        );

        // Enquanto vazia, ainda não deve ter sido persistida
        expect(boxes, isEmpty);

        // Digita texto contendo letras de atalho (p, t, l, m, x, r, e, s)
        final inlineField = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>)
                  .value
                  .startsWith('drawing-textbox-inline-input-'),
        );
        await tester.enterText(inlineField, 'Teorema de Gauss ptl mxres');
        await tester.pumpAndSettle();

        // Testa tecla de atalho 'p' e 'x' durante a edição: não pode criar nova caixa
        await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await tester.pumpAndSettle();
        expect(boxes.length, 1);

        // Formata direto pela barrinha flutuante (Negrito, Itálico, A+, Fundo Creme)
        await tester.tap(find.byTooltip('Negrito'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Itálico'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Aumentar fonte'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Fundo da caixa'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Creme'));
        await tester.pumpAndSettle();

        // Conclui a edição inline
        await tester.tap(find.byTooltip('Concluir edição'));
        await tester.pumpAndSettle();

        expect(boxes.length, 1);
        final created = boxes.single;
        expect(created.text, 'Teorema de Gauss ptl mxres');
        expect(created.bold, isTrue);
        expect(created.italic, isTrue);
        expect(created.backgroundArgb, 0xF2FEF9C3);
        expect(created.fontSize, 26.0);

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

        // Reabre edição inline tocando novamente na caixa selecionada
        await tester.tap(find.text('Teorema de Gauss ptl mxres'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('drawing-textbox-inline-input-${created.id}')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(ValueKey('drawing-textbox-inline-input-${created.id}')),
          'Texto editado inline',
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(boxes.single.text, 'Texto editado inline');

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
      'Mobile (360×740): edita caixa de texto inline sem modal e descarta caixa vazia ao concluir',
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

        // Criar e concluir sem digitar deve descartar a caixa vazia
        await tester.tap(find.byTooltip('Adicionar caixa de texto'));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Concluir edição'));
        await tester.pumpAndSettle();
        expect(boxes, isEmpty);

        // Criar, digitar inline e concluir
        await tester.tap(find.byTooltip('Adicionar caixa de texto'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final inlineField = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>)
                  .value
                  .startsWith('drawing-textbox-inline-input-'),
        );
        await tester.enterText(inlineField, 'Legenda celular');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Concluir edição'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(boxes.length, 1);
        expect(boxes.single.text, 'Legenda celular');

        // Reabre edição inline pelo botão da barrinha flutuante
        await tester.tap(find.byTooltip('Editar texto'));
        await tester.pumpAndSettle();
        await tester.enterText(inlineField, 'Legenda atualizada');
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Concluir edição'));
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
