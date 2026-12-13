import 'dart:io';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/app.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/app/router.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/notes/presentation/subject_notes_hub.dart';
import 'package:study_notes/features/settings/presentation/settings_providers.dart';
import 'package:study_notes/features/subjects/presentation/subjects_page.dart';
import 'package:study_notes/features/subjects/presentation/subjects_sidebar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  test('SQLite v1 cria o esquema e recupera notas e tema ao reabrir o arquivo',
      () async {
    final dir = await Directory.systemTemp.createTemp('study_notes_1a_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/base.sqlite');
    final db = AppDatabase(NativeDatabase(file));
    late String id;
    try {
      final rows = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
          .get();
      expect(
          rows.map((row) => row.read<String>('name')),
          containsAll([
            'subjects',
            'notes',
            'tags',
            'note_tags',
            'note_blocks',
            'drawing_strokes',
            'media_assets',
            'note_media_refs',
            'app_settings',
            'sync_outbox',
            'sync_state',
            'notes_fts',
          ]));
      expect(
          (await db.customSelect('PRAGMA foreign_keys').getSingle())
              .data
              .values
              .single,
          1);
      final subject = await db.subjectDao
          .createSubject(name: 'Física', colorHex: '#224466', iconKey: 'book');
      id = await db.noteDao.createNote(subjectId: subject.id, title: 'Óptica');
      final scope = ProviderContainer(
          overrides: [databaseProvider.overrideWithValue(db)]);
      try {
        expect(await scope.read(themeModeProvider.future), ThemeMode.system);
        await scope.read(saveThemeProvider)(ThemeMode.dark);
      } finally {
        scope.dispose();
      }
    } finally {
      await db.close();
    }
    final reopened = AppDatabase(NativeDatabase(file));
    final scope = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(reopened)]);
    try {
      expect(await scope.read(themeModeProvider.future), ThemeMode.dark);
      expect((await reopened.noteDao.watchNoteById(id).first)?.title, 'Óptica');
    } finally {
      scope.dispose();
      await reopened.close();
    }
  });

  Future<ProviderContainer> start(
      WidgetTester tester, AppDatabase db, double width) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 820);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scope =
        ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);
    addTearDown(scope.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: scope, child: const StudyNotesApp()));
    await tester.pumpAndSettle();
    return scope;
  }

  testWidgets('tema inicial, claro, escuro e acompanhamento do sistema',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.settingsDao.setSetting('theme_mode', 'dark');
    final scope = await start(tester, db, 400);
    ThemeMode? mode() =>
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode;
    expect(mode(), ThemeMode.dark);
    scope.read(routerProvider).go('/settings');
    await tester.pumpAndSettle();
    for (final option in {
      'Claro': ThemeMode.light,
      'Escuro': ThemeMode.dark,
      'Sistema': ThemeMode.system
    }.entries) {
      await tester.tap(find.text(option.key).first);
      await tester.pumpAndSettle();
      expect(mode(), option.value);
      expect(await db.settingsDao.getSetting('theme_mode'), option.value.name);
    }
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    for (final value in Brightness.values) {
      tester.platformDispatcher.platformBrightnessTestValue = value;
      await tester.pumpAndSettle();
      expect(Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
          value);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('matéria, lista e editor mantêm a seleção ao cruzar 600 e 1024',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final subject = await db.subjectDao
        .createSubject(name: 'História', colorHex: '#224466', iconKey: 'book');
    final note =
        await db.noteDao.createNote(subjectId: subject.id, title: 'Revoluções');
    final scope = await start(tester, db, 390);
    expect(find.byType(SubjectsPage), findsOneWidget);
    await tester.tap(find.text('História').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Revoluções').first);
    await tester.pumpAndSettle();
    expect(scope.read(selectedNoteIdProvider), note);
    final title = find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == 'Revoluções');
    await tester.enterText(title, 'Revolução Industrial');
    final editor =
        tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
    await editor.apply(editor.transaction
      ..insertText(editor.document.root.children.first, 0, 'Conteúdo da aula'));
    await tester.pump();
    for (final w in [600.0, 1024.0, 1025.0, 599.0]) {
      tester.view.physicalSize = Size(w, 820);
      await tester.pumpAndSettle();
      expect(find.byType(AppFlowyEditor), findsOneWidget);
      expect(find.byType(SubjectsSidebar),
          w > 1024 ? findsOneWidget : findsNothing);
      expect(find.text('Revolução Industrial'), findsWidgets);
    }
    final flowBlocks = (await db.noteDao.getBlocksForNote(note))
        .where((b) => !DocumentMapper.isCanvasMetaType(b.type))
        .toList();
    expect(flowBlocks.single.plainText, 'Conteúdo da aula');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SubjectNotesHub), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SubjectsPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
