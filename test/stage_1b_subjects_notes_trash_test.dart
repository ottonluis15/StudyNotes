import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/app.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/app/shell/adaptive_workspace_shell.dart';
import 'package:study_notes/app/theme/app_theme.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/data/repositories/local_note_repository.dart';
import 'package:study_notes/data/repositories/local_subject_repository.dart';
import 'package:study_notes/features/notes/domain/note_entity.dart';
import 'package:study_notes/features/notes/presentation/note_list_pane.dart';
import 'package:study_notes/features/subjects/presentation/subjects_page.dart';
import 'package:study_notes/features/subjects/presentation/subjects_providers.dart';
import 'package:study_notes/features/trash/presentation/trash_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('Etapa 1B — Repositórios de Matérias, Notas e Lixeira', () {
    late AppDatabase db;
    late LocalSubjectRepository subjectRepo;
    late LocalNoteRepository noteRepo;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      subjectRepo = LocalSubjectRepository(db.subjectDao);
      noteRepo = LocalNoteRepository(db.noteDao);
    });

    tearDown(() => db.close());

    test('CRUD de matérias com validação, arquivamento e restauração por lote',
        () async {
      await expectLater(
        subjectRepo.createSubject(
          name: '   ',
          colorHex: '#4F46E5',
          iconKey: 'book',
        ),
        throwsArgumentError,
      );

      final bio = await subjectRepo.createSubject(
        name: 'Biologia',
        colorHex: '#059669',
        iconKey: 'dna',
      );
      await subjectRepo.updateSubject(
        id: bio.id,
        name: 'Biologia Celular',
        colorHex: '#0891B2',
        iconKey: 'flask',
      );

      final updated = await subjectRepo.watchSubjectById(bio.id).first;
      expect(updated?.name, 'Biologia Celular');
      expect(updated?.colorHex, '#0891B2');
      expect(updated?.iconKey, 'flask');

      // Arquivar e desarquivar.
      await subjectRepo.setArchived(bio.id, archived: true);
      expect((await subjectRepo.watchSubjects(archived: true).first).length, 1);
      await subjectRepo.setArchived(bio.id, archived: false);
      expect((await subjectRepo.watchSubjects(archived: false).first).length, 1);

      // Cria 2 notas; envia 1 para a lixeira ANTES de excluir a matéria.
      final n1 = await noteRepo.createNote(subjectId: bio.id, title: 'Mitose');
      final n2 = await noteRepo.createNote(subjectId: bio.id, title: 'Meiose');
      await noteRepo.moveToTrash(n1);

      // Excluir matéria deve levar apenas n2 no lote da matéria.
      await subjectRepo.moveToTrash(bio.id);
      expect(await subjectRepo.watchSubjects(archived: false).first, isEmpty);
      final trashedSubjects = await subjectRepo.watchTrashedSubjects().first;
      expect(trashedSubjects.length, 1);
      expect(trashedSubjects.first.noteCount, 1);

      // Restaurar a matéria restaura n2 (do lote), mas mantém n1 na lixeira.
      await subjectRepo.restoreFromTrash(bio.id);
      final activeNotes = await noteRepo.watchNotes(subjectId: bio.id).first;
      expect(activeNotes.map((n) => n.id), [n2]);
      final stillTrashed = await noteRepo.watchTrashedNotes().first;
      expect(stillTrashed.map((n) => n.id), [n1]);

      // FTS5 foi reconstruído para n2 e continua sem n1.
      final searchN2 = await db.tagAndSearchDao.searchNotes(query: 'Meiose');
      expect(searchN2.map((r) => r.noteId), [n2]);
      final searchN1 = await db.tagAndSearchDao.searchNotes(query: 'Mitose');
      expect(searchN1, isEmpty);
    });

    test('CRUD de notas, lixeira, restauração com matéria excluída e esvaziar',
        () async {
      final hist = await subjectRepo.createSubject(
        name: 'História',
        colorHex: '#D97706',
        iconKey: 'landmark',
      );
      final geo = await subjectRepo.createSubject(
        name: 'Geografia',
        colorHex: '#2563EB',
        iconKey: 'globe',
      );

      final noteId = await noteRepo.createNote(
        subjectId: hist.id,
        title: 'Idade Média',
      );
      await noteRepo.renameNote(noteId, 'Baixa Idade Média');
      final copyId = await noteRepo.duplicateNote(noteId);
      await noteRepo.moveNote(noteId: copyId, targetSubjectId: geo.id);

      expect(
        (await noteRepo.watchNoteById(copyId).first)?.subjectId,
        geo.id,
      );

      // Move matéria História (e sua nota) para a lixeira.
      await subjectRepo.moveToTrash(hist.id);
      expect(await noteRepo.watchTrashCount().first, 1);

      // Restaurar a nota individualmente reativa a matéria proprietária.
      await noteRepo.restoreFromTrash(noteId);
      expect((await subjectRepo.watchSubjectById(hist.id).first)?.name, 'História');
      expect(
        (await noteRepo.watchNoteById(noteId).first)?.title,
        'Baixa Idade Média',
      );

      // Enviar cópia à lixeira e esvaziar lixeira preserva a nota ativa.
      await noteRepo.moveToTrash(copyId);
      expect(await noteRepo.watchTrashCount().first, 1);
      await noteRepo.emptyTrash();
      expect(await noteRepo.watchTrashCount().first, 0);
      expect(await noteRepo.watchTrashedNotes().first, isEmpty);
      expect(await noteRepo.watchNoteById(noteId).first, isNotNull);
    });
  });

  group('Etapa 1B — Telas, estados vazios, erros e lixeira', () {
    testWidgets('fluxo completo no desktop: criar matéria, nota, lixeira e restaurar',
        (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const StudyNotesApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Estado vazio inicial na Página Inicial de Matérias.
      expect(find.text('Nenhuma matéria criada'), findsOneWidget);

      // Cria matéria e nota.
      final sub = await db.subjectDao.createSubject(
        name: 'Química',
        colorHex: '#059669',
        iconKey: 'flask',
      );
      await db.noteDao.createNote(subjectId: sub.id, title: 'Estequiometria');
      await tester.pumpAndSettle();

      expect(find.text('Química'), findsWidgets);
      // Abre a central visual da matéria clicando nela.
      await tester.tap(find.text('Química').last);
      await tester.pumpAndSettle();
      expect(find.text('Estequiometria'), findsWidgets);

      // Move nota para lixeira via repositório e abre a seção Lixeira na sidebar.
      final notes = await db.noteDao.watchNotes(subjectId: sub.id).first;
      await db.noteDao.deleteNote(notes.single.id);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lixeira'));
      await tester.pumpAndSettle();

      expect(find.byType(TrashPane), findsOneWidget);
      expect(find.text('Estequiometria'), findsOneWidget);

      // Restaura pela UI da lixeira.
      await tester.tap(find.text('Restaurar'));
      await tester.pumpAndSettle();

      expect(find.text('Nenhuma nota na lixeira'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });

    testWidgets('exibe estado de erro com botão Tentar novamente nas listas',
        (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Erro na tela de matérias.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            activeSubjectsProvider.overrideWith(
              (ref) => Stream.error(Exception('falha simulada')),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const SubjectsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Erro ao carregar matérias'), findsOneWidget);
      expect(find.text('Tentar novamente'), findsOneWidget);

      // Erro no painel de notas.
      var retried = false;
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: NoteListPane(
                notesAsync: AsyncValue<List<NoteEntity>>.error(
                  Exception('erro de leitura'),
                  StackTrace.empty,
                ),
                headerTitle: 'Notas',
                onNoteTap: (_) {},
                onCreateNote: null,
                onRetry: () => retried = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Erro ao carregar notas'), findsOneWidget);
      await tester.tap(find.text('Tentar novamente'));
      expect(retried, isTrue);

      // Valida responsividade estreita (320x640, texto 1.4x) com botão de Lixeira.
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.4)),
              child: child!,
            ),
            home: const AdaptiveWorkspaceShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  });
}
