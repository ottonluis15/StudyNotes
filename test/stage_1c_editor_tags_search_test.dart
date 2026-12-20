import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/daos/note_dao.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/data/repositories/local_search_repository.dart';
import 'package:study_notes/data/repositories/local_tag_repository.dart';
import 'package:study_notes/features/editor/presentation/blocks/code_block_component.dart';
import 'package:study_notes/features/editor/presentation/editor_shortcuts.dart';
import 'package:study_notes/features/editor/presentation/editor_toolbar.dart';
import 'package:study_notes/features/search/presentation/search_and_tags_page.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
  });

  group('Editor de texto rico e atalhos (Etapa 1C)', () {
    test('toggleBlockType alterna blocos, reverte para parágrafo e aceita seleção múltipla', () async {
      final editor = EditorState(
        document: Document(
          root: Node(
            type: PageBlockKeys.type,
            children: [
              paragraphNode(text: 'Linha 1'),
              paragraphNode(text: 'Linha 2'),
            ],
          ),
        ),
      );
      addTearDown(editor.dispose);

      editor.selection = Selection.collapsed(Position(path: [0], offset: 2));

      await toggleBlockType(
        editor,
        HeadingBlockKeys.type,
        extra: {HeadingBlockKeys.level: 1},
      );
      expect(editor.getNodeAtPath([0])!.type, HeadingBlockKeys.type);
      expect(editor.getNodeAtPath([0])!.attributes[HeadingBlockKeys.level], 1);

      // Reaplicar o mesmo título reverte para parágrafo preservando o texto.
      await toggleBlockType(
        editor,
        HeadingBlockKeys.type,
        extra: {HeadingBlockKeys.level: 1},
      );
      expect(editor.getNodeAtPath([0])!.type, ParagraphBlockKeys.type);
      expect(editor.getNodeAtPath([0])!.delta!.toPlainText(), 'Linha 1');

      // Seleção abrangendo dois blocos converte ambos para checklist.
      editor.selection = Selection(
        start: Position(path: [0], offset: 0),
        end: Position(path: [1], offset: 4),
      );
      await toggleBlockType(
        editor,
        TodoListBlockKeys.type,
        extra: {TodoListBlockKeys.checked: false},
      );
      expect(editor.getNodeAtPath([0])!.type, TodoListBlockKeys.type);
      expect(editor.getNodeAtPath([1])!.type, TodoListBlockKeys.type);
      expect(editor.getNodeAtPath([1])!.delta!.toPlainText(), 'Linha 2');

      // Inserção de bloco de código e divisor.
      editor.selection = Selection.collapsed(Position(path: [1], offset: 0));
      await insertCodeBlock(editor, language: 'python', initialCode: 'print(1)');
      expect(editor.getNodeAtPath([2])!.type, CodeBlockKeys.type);
      expect(editor.getNodeAtPath([2])!.attributes[CodeBlockKeys.language], 'python');

      editor.selection = Selection.collapsed(Position(path: [3], offset: 0));
      await insertDividerBlock(editor);
      expect(editor.getNodeAtPath([4])!.type, DividerBlockKeys.type);
    });

    test('atalhos Markdown (> e ```) convertem em citação e bloco de código', () async {
      final editor = EditorState(
        document: Document(
          root: Node(
            type: PageBlockKeys.type,
            children: [
              paragraphNode(text: '>'),
              paragraphNode(text: '```py'),
            ],
          ),
        ),
      );
      addTearDown(editor.dispose);

      editor.selection = Selection.collapsed(Position(path: [0], offset: 1));
      final quoted = await formatGreaterThanToQuote.execute(editor);
      expect(quoted, isTrue);
      expect(editor.getNodeAtPath([0])!.type, QuoteBlockKeys.type);

      editor.selection = Selection.collapsed(Position(path: [1], offset: 5));
      final coded = await formatBackticksToCodeOnSpace.execute(editor);
      expect(coded, isTrue);
      expect(editor.getNodeAtPath([1])!.type, CodeBlockKeys.type);
      expect(
        editor.getNodeAtPath([1])!.attributes[CodeBlockKeys.language],
        'python',
      );
    });

    testWidgets('EditorToolbar controla estado de desfazer e abre diálogo de atalhos', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 600);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final editor = EditorState(
        document: Document(
          root: Node(
            type: PageBlockKeys.type,
            children: [paragraphNode(text: 'Estudo')],
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EditorToolbar(
              editorState: editor,
              mediaMenu: const SizedBox(),
              onInsertDrawing: () {},
            ),
          ),
        ),
      );

      IconButton findBtn(String tooltip) => tester.widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == tooltip,
            ),
          );

      expect(findBtn('Desfazer (Ctrl+Z)').onPressed, isNull);

      final tx = editor.transaction
        ..insertText(editor.document.root.children.first, 6, ' ativo');
      await editor.apply(tx);
      await tester.pump();
      expect(findBtn('Desfazer (Ctrl+Z)').onPressed, isNotNull);

      await tester.tap(find.byTooltip('Atalhos do editor'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Todos os atalhos'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Ctrl/Cmd + B / I / U / E'),
        120,
        scrollable: find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Ctrl/Cmd + B / I / U / E'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      editor.dispose();
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('Tags e Busca Global FTS5 (Etapa 1C)', () {
    late AppDatabase db;
    late LocalTagRepository tagRepo;
    late LocalSearchRepository searchRepo;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      tagRepo = LocalTagRepository(db.tagAndSearchDao);
      searchRepo = LocalSearchRepository(db.tagAndSearchDao);
    });

    tearDown(() => db.close());

    test('CRUD de tags, múltiplas tags por nota, filtro e busca por título/conteúdo/#tag', () async {
      final math = await db.subjectDao.createSubject(
        name: 'Matemática',
        colorHex: '#2563EB',
        iconKey: 'calculator',
      );
      final bio = await db.subjectDao.createSubject(
        name: 'Biologia',
        colorHex: '#059669',
        iconKey: 'dna',
      );

      final n1 = await db.noteDao.createNote(
        subjectId: math.id,
        title: 'Equações Diferenciais',
      );
      await db.noteDao.saveNoteBlocks(
        noteId: n1,
        previewText: 'Integração por partes e séries de Taylor.',
        blocks: [
          NoteBlockWriteModel(
            id: 'b1',
            type: 'paragraph',
            orderKey: 'V',
            contentJson: jsonEncode({
              'delta': [
                {'insert': 'Integração por partes e séries de Taylor.'},
              ],
            }),
            plainText: 'Integração por partes e séries de Taylor.',
          ),
        ],
      );

      final n2 = await db.noteDao.createNote(
        subjectId: bio.id,
        title: 'Genética Mendeliana',
      );

      // Normaliza prefixo '#' e bloqueia duplicata.
      final prova = await tagRepo.createTag(name: '#Prova', colorHex: '#DC2626');
      expect(prova.name, 'Prova');
      await expectLater(
        () => tagRepo.createTag(name: 'prova', colorHex: '#2563EB'),
        throwsStateError,
      );

      final revisao =
          await tagRepo.createTag(name: 'Revisão', colorHex: '#D97706');

      // Múltiplas tags na mesma nota.
      await tagRepo.setNoteTags(noteId: n1, tagIds: {prova.id, revisao.id});
      await tagRepo.setNoteTags(noteId: n2, tagIds: {revisao.id});

      // Busca por título sem acento.
      final byTitle = await searchRepo.searchNotes(query: 'equacoes');
      expect(byTitle.map((r) => r.noteId), [n1]);
      expect(byTitle.first.tags.length, 2);

      // Busca por conteúdo sem acento com destaque no trecho.
      final byContent = await searchRepo.searchNotes(query: 'integracao');
      expect(byContent.map((r) => r.noteId), [n1]);
      expect(byContent.first.snippet, contains('«'));

      // Busca por #tag funciona e retorna apenas notas com aquela tag.
      final byHashTag = await searchRepo.searchNotes(query: '#prova');
      expect(byHashTag.map((r) => r.noteId), [n1]);

      // Filtro combinado por múltiplas tags.
      final byBothTags = await searchRepo.searchNotes(
        query: '',
        tagIds: {prova.id, revisao.id},
      );
      expect(byBothTags.map((r) => r.noteId), [n1]);

      // Consulta composta apenas por símbolos retorna sem resultados.
      final symbolOnly = await searchRepo.searchNotes(query: '!!! ###');
      expect(symbolOnly, isEmpty);

      // Editar tag atualiza o índice FTS5.
      await tagRepo.updateTag(
        id: prova.id,
        name: 'Simulado',
        colorHex: '#7C3AED',
      );
      final byRenamedTag = await searchRepo.searchNotes(query: '#simulado');
      expect(byRenamedTag.map((r) => r.noteId), [n1]);

      // Excluir tag remove vínculo sem apagar a nota.
      await tagRepo.deleteTag(prova.id);
      final noteAfterDelete = await db.noteDao.watchNoteById(n1).first;
      expect(noteAfterDelete, isNotNull);
      expect(noteAfterDelete!.tags.map((t) => t.id), [revisao.id]);

      // Mover matéria para lixeira desconta suas notas na contagem das tags.
      await db.subjectDao.deleteSubject(bio.id);
      final allTags = await tagRepo.watchAllTags().first;
      expect(allTags.single.id, revisao.id);
      expect(allTags.single.noteCount, 1);
    });

    testWidgets('SearchAndTagsPage exibe estado sem resultados e limpa filtros', (tester) async {
      final subj = await db.subjectDao.createSubject(
        name: 'História',
        colorHex: '#EA580C',
        iconKey: 'book',
      );
      final noteId = await db.noteDao.createNote(
        subjectId: subj.id,
        title: 'Revolução Industrial',
      );
      final tag = await tagRepo.createTag(name: 'ENEM', colorHex: '#2563EB');
      await tagRepo.setNoteTags(noteId: noteId, tagIds: {tag.id});

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(home: SearchAndTagsPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Revolução Industrial'), findsOneWidget);
      expect(find.text('#ENEM'), findsWidgets);

      // Termo inexistente dispara estado de "Nenhum resultado encontrado".
      await tester.enterText(find.byType(TextField).first, 'termoinexistente');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(find.text('Nenhum resultado encontrado'), findsOneWidget);
      expect(find.text('Limpar filtros'), findsWidgets);

      // Limpar filtros restaura os resultados.
      await tester.tap(find.text('Limpar filtros').first);
      await tester.pumpAndSettle();
      expect(find.text('Revolução Industrial'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 300));
    });
  });
}
