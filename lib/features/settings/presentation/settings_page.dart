import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/layout/breakpoints.dart';
import '../../sync/presentation/sync_settings_card.dart';
import 'app_update_card.dart';
import 'backup_card.dart';
import 'settings_providers.dart';

/// Tela de Configurações: tema (Claro/Escuro/Sistema), tamanho da fonte e atalhos.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final themeMode =
        ref.watch(themeModeProvider).valueOrNull ?? ThemeMode.system;
    final fontSize = ref.watch(editorFontSizeProvider);
    final isCompact = Breakpoints.isCompact(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Configurações')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const _SectionHeader(
                  icon: LucideIcons.palette, title: 'Aparência'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Tema do aplicativo',
                          style: theme.textTheme.titleSmall),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: LayoutBuilder(
                            builder: (context, constraints) =>
                                SegmentedButton<ThemeMode>(
                                  direction: constraints.maxWidth <
                                          150 +
                                              10 *
                                                  MediaQuery.textScalerOf(
                                                          context)
                                                      .scale(14)
                                      ? Axis.vertical
                                      : Axis.horizontal,
                                  segments: const [
                                    ButtonSegment(
                                        value: ThemeMode.system,
                                        label: Text('Sistema'),
                                        icon: Icon(LucideIcons.monitor,
                                            size: 16)),
                                    ButtonSegment(
                                        value: ThemeMode.light,
                                        label: Text('Claro'),
                                        icon: Icon(LucideIcons.sun, size: 16)),
                                    ButtonSegment(
                                        value: ThemeMode.dark,
                                        label: Text('Escuro'),
                                        icon: Icon(LucideIcons.moon, size: 16)),
                                  ],
                                  selected: {themeMode},
                                  onSelectionChanged: (v) async {
                                    try {
                                      await ref
                                          .read(saveThemeProvider)(v.first);
                                    } catch (_) {
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                            content: Text(
                                                'Não foi possível salvar o tema. Tente novamente.')),
                                      );
                                    }
                                  },
                                )),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                              child: Text('Tamanho do texto no editor',
                                  style: theme.textTheme.titleSmall)),
                          const SizedBox(width: 8),
                          Text('${fontSize.toInt()} px'),
                        ],
                      ),
                      Slider(
                        value: fontSize,
                        min: 14,
                        max: 20,
                        divisions: 6,
                        label: '${fontSize.toInt()} px',
                        onChanged: (v) => ref
                            .read(editorFontSizeProvider.notifier)
                            .setFontSize(v),
                      ),
                    ],
                  ),
                ),
              ),
              if (!isCompact) ...[
                const SizedBox(height: 18),
                const _SectionHeader(
                    icon: LucideIcons.keyboard,
                    title: 'Atalhos de teclado (Desktop)'),
                const Card(
                  child: Column(
                    children: [
                      _ShortcutRow(
                          'Mostrar todos os atalhos (global)', 'Ctrl / Cmd + ;'),
                      Divider(),
                      _ShortcutRow('Nova folha / Folha ant. e próx.',
                          'Ctrl+Alt+N · Alt+PgUp/Dn'),
                      Divider(),
                      _ShortcutRow(
                          'Busca rápida (Command Palette)', 'Ctrl / Cmd + K'),
                      Divider(),
                      _ShortcutRow(
                          'Nova nota na matéria atual', 'Ctrl / Cmd + N'),
                      Divider(),
                      _ShortcutRow('Alternar modo foco', 'Ctrl / Cmd + \\'),
                      Divider(),
                      _ShortcutRow(
                          'Modos Texto / Caneta / Mover', 'Alt + 1 / 2 / 3'),
                      Divider(),
                      _ShortcutRow('Zoom (+ / -) e Ajustar folha',
                          'Ctrl / Cmd + + / - / 0'),
                      Divider(),
                      _ShortcutRow('Centralizar folha', 'Alt + C'),
                      Divider(),
                      _ShortcutRow(
                          'Papel e cor de fundo', 'Ctrl / Cmd + Shift + P'),
                      Divider(),
                      _ShortcutRow(
                          'Ferramentas no modo Caneta', 'P T L M · G · E · S · R'),
                      Divider(),
                      _ShortcutRow('Espessura / Girar imagem', '[ / ] · Q / E'),
                      Divider(),
                      _ShortcutRow('Negrito / Itálico / Sublinhado',
                          'Ctrl / Cmd + B / I / U'),
                      Divider(),
                      _ShortcutRow(
                          'Guia completo de atalhos', 'Ctrl / Cmd + /'),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              const _SectionHeader(
                  icon: LucideIcons.cloud,
                  title: 'Sincronização na nuvem (Opcional)'),
              const SyncSettingsCard(),
              const SizedBox(height: 18),
              const _SectionHeader(
                  icon: LucideIcons.database, title: 'Backup e restauração'),
              const BackupCard(),
              const SizedBox(height: 18),
              const _SectionHeader(
                  icon: LucideIcons.download, title: 'Atualizações'),
              const AppUpdateCard(),
              const SizedBox(height: 18),
              const _SectionHeader(
                  icon: LucideIcons.hardDrive, title: 'Armazenamento'),
              const Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(LucideIcons.hardDrive, size: 19),
                      title: Text('Modo offline-first ativo'),
                      subtitle: Text(
                          'Notas, tags e índices FTS5 salvos automaticamente no SQLite local.'),
                    ),
                    Divider(),
                    ListTile(
                      leading: Icon(LucideIcons.penTool, size: 19),
                      title: Text('Caneta & Mesa Digitalizadora'),
                      subtitle: Text(
                          'Desenhe direto sobre a folha com stylus/mesa ou use o modo Caneta (Alt+2), incluindo balde, régua e formas inteligentes.'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
              child: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.primary,
            ),
          )),
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow(this.action, this.keys);

  final String action;
  final String keys;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(action, style: theme.textTheme.bodyMedium),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(keys,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    )),
              ),
            ],
          )),
    );
  }
}
