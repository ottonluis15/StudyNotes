import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/app/shell/adaptive_workspace_shell.dart';
import 'package:study_notes/app/theme/app_theme.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/settings/presentation/settings_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDateFormatting('pt_BR');
    await (FontLoader('Roboto')
          ..addFont(rootBundle.load('assets/fonts/roboto-regular.ttf')))
        .load();
  });
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.subjectDao.createSubject(
        name: 'Fundamentos da programação orientada a objetos',
        colorHex: '#2563EB',
        iconKey: 'book');
  });
  tearDown(() => db.close());
  Future<void> show(WidgetTester tester, Widget screen, Size size,
      {double scale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: size.width >= 600 ? ThemeMode.dark : ThemeMode.light,
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: screen,
        )));
    await tester.pumpAndSettle();
  }

  Future<void> closeScreen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('matéria com nome longo cabe na grade do celular',
      (tester) async {
    await show(tester, const AdaptiveWorkspaceShell(), const Size(320, 640),
        scale: 1.4);
    expect(find.textContaining('Fundamentos'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await closeScreen(tester);
  });

  testWidgets('configurações e atalhos cabem com texto ampliado',
      (tester) async {
    await show(tester, const SettingsPage(), const Size(320, 640), scale: 1.7);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.text('Restaurar backup'), 160,
        scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);
    await closeScreen(tester);
  });

  for (final width in [680.0, 1200.0]) {
    testWidgets('estado vazio cabe na janela de largura $width',
        (tester) async {
      await show(tester, const AdaptiveWorkspaceShell(), Size(width, 350));
      expect(find.text('Selecione ou crie uma nota'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await closeScreen(tester);
    });
  }
}
