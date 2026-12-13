import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/editor/application/note_autosave.dart';
import '../features/settings/presentation/settings_providers.dart';
import '../features/sync/presentation/sync_providers.dart';
import 'di/providers.dart';
import 'router.dart';
import 'theme/app_theme.dart';

class StudyNotesApp extends ConsumerStatefulWidget {
  const StudyNotesApp({super.key});

  @override
  ConsumerState<StudyNotesApp> createState() => _StudyNotesAppState();
}

class _StudyNotesAppState extends ConsumerState<StudyNotesApp> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(
      onExitRequested: _beforeExit,
      onResume: _onResume,
    );
  }

  void _onResume() {
    unawaited(
      ref.read(syncControllerProvider.notifier).syncIfEnabled(silent: true),
    );
  }

  Future<AppExitResponse> _beforeExit() async {
    final queue = ref.read(noteWritesProvider);
    final editors = ref.read(editorSaveCallbacksProvider).toList();
    try {
      await Future.wait(editors.map((flush) => flush()));
      await queue.drain();
      return AppExitResponse.exit;
    } catch (_) {
      return AppExitResponse.cancel;
    }
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final preference = ref.watch(themeModeProvider);
    if (!preference.hasValue) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: preference.hasError
                ? FilledButton(
                    onPressed: () => ref.invalidate(themeModeProvider),
                    child:
                        const Text('Falha ao abrir o banco. Tentar novamente'),
                  )
                : const CircularProgressIndicator(),
          ),
        ),
      );
    }

    return MaterialApp.router(
      title: 'Caderno de Estudos',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: preference.requireValue,
      routerConfig: router,
      supportedLocales: const [
        Locale('pt', 'BR'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        AppFlowyEditorLocalizations.delegate,
      ],
    );
  }
}
