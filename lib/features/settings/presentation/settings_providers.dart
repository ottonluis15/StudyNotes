import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';

const String _kThemeModeKey = 'theme_mode';
const String _kEditorFontSizeKey = 'editor_font_size';

/// A leitura inicial e as alterações locais usam a mesma fonte de verdade.
final themeModeProvider = StreamProvider<ThemeMode>((ref) {
  return ref
      .watch(databaseProvider)
      .settingsDao
      .watchSetting(_kThemeModeKey)
      .map((raw) => switch (raw) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          })
      .distinct();
});

final saveThemeProvider = Provider<Future<void> Function(ThemeMode)>((ref) {
  final dao = ref.watch(databaseProvider).settingsDao;
  return (mode) => dao.setSetting(_kThemeModeKey, mode.name);
});

/// Controla e persiste o tamanho base de fonte do editor.
class EditorFontSizeNotifier extends Notifier<double> {
  @override
  double build() {
    unawaited(_load());
    return 16.0;
  }

  Future<void> _load() async {
    final raw = await ref
        .read(databaseProvider)
        .settingsDao
        .getSetting(_kEditorFontSizeKey);
    final parsed = raw == null ? null : double.tryParse(raw);
    if (parsed != null && parsed >= 13 && parsed <= 22) {
      state = parsed;
    }
  }

  Future<void> setFontSize(double size) async {
    state = size;
    await ref
        .read(databaseProvider)
        .settingsDao
        .setSetting(_kEditorFontSizeKey, size.toStringAsFixed(1));
  }
}

final editorFontSizeProvider = NotifierProvider<EditorFontSizeNotifier, double>(
  EditorFontSizeNotifier.new,
);
