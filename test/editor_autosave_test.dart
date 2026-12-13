import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/presentation/note_editor_pane.dart';

void main() {
  late AppDatabase db;
  late String firstId;
  late String secondId;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final subject = await db.subjectDao.createSubject(
      name: 'História',
      colorHex: '#123456',
      iconKey: 'book',
    );
    firstId = await db.noteDao.createNote(subjectId: subject.id, title: 'A');
    secondId = await db.noteDao.createNote(subjectId: subject.id, title: 'B');
  });
  tearDown(() => db.close());

  testWidgets('trocar de nota antes do salvamento preserva título e conteúdo',
      (tester) async {
    final selected = ValueNotifier(firstId);
    addTearDown(selected.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          localizationsDelegates: [AppFlowyEditorLocalizations.delegate],
          home: Scaffold(
            body: ValueListenableBuilder<String>(
              valueListenable: selected,
              builder: (_, id, __) => NoteEditorPane(key: ValueKey(id), noteId: id),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final editor = tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    final paragraph = editor.document.root.children.first;
    await tester.enterText(find.byType(TextField).first, 'Aula de hoje');
    await editor.apply(editor.transaction..insertText(paragraph, 0, 'Última frase.'));
    await tester.pump();
    expect(find.text('Salvando...'), findsOneWidget);

    selected.value = secondId;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final firstBlocks = (await db.noteDao.getBlocksForNote(firstId))
        .where((b) => !DocumentMapper.isCanvasMetaType(b.type))
        .toList();
    final secondBlocks = (await db.noteDao.getBlocksForNote(secondId))
        .where((b) => !DocumentMapper.isCanvasMetaType(b.type))
        .toList();
    expect(firstBlocks.single.plainText, 'Última frase.');
    expect((await db.noteDao.watchNoteById(firstId).first)!.title, 'Aula de hoje');
    expect(secondBlocks.single.plainText, isEmpty);
    expect((await db.noteDao.watchNoteById(secondId).first)!.title, 'B');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
