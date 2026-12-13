import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../data/sync/sync_models.dart';
import 'sync_providers.dart';

/// Cartão de configuração e status da sincronização opcional na nuvem (Supabase).
class SyncSettingsCard extends ConsumerStatefulWidget {
  const SyncSettingsCard({super.key});

  @override
  ConsumerState<SyncSettingsCard> createState() => _SyncSettingsCardState();
}

class _SyncSettingsCardState extends ConsumerState<SyncSettingsCard> {
  final _urlController = TextEditingController();
  final _anonKeyController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _prefilled = false;
  bool _createAccount = false;

  @override
  void dispose() {
    _urlController.dispose();
    _anonKeyController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _prefillIfNeeded(SyncConfig config) {
    if (_prefilled) return;
    if (config.supabaseUrl.isNotEmpty) {
      _urlController.text = config.supabaseUrl;
    }
    if (config.supabaseAnonKey.isNotEmpty) {
      _anonKeyController.text = config.supabaseAnonKey;
    }
    if ((config.userEmail ?? '').isNotEmpty) {
      _emailController.text = config.userEmail!;
    }
    _prefilled = true;
  }

  Future<void> _submitAuth() async {
    await ref.read(syncControllerProvider.notifier).authenticate(
          supabaseUrl: _urlController.text,
          supabaseAnonKey: _anonKeyController.text,
          email: _emailController.text,
          password: _passwordController.text,
          createAccount: _createAccount,
        );
    if (mounted && ref.read(syncControllerProvider).config.isSignedIn) {
      _passwordController.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ui = ref.watch(syncControllerProvider);
    final pendingCount = ref.watch(pendingSyncCountProvider).valueOrNull ?? 0;
    if (ui.initialized) {
      _prefillIfNeeded(ui.config);
    }

    final (badgeLabel, badgeIcon, badgeColor) = switch (ui.phase) {
      SyncPhase.disabled => (
          'Desativada (offline)',
          LucideIcons.cloudOff,
          theme.colorScheme.onSurfaceVariant,
        ),
      SyncPhase.idle => (
          pendingCount > 0 ? '$pendingCount pendente(s)' : 'Pronta',
          LucideIcons.cloud,
          theme.colorScheme.primary,
        ),
      SyncPhase.syncing => (
          'Sincronizando...',
          LucideIcons.refreshCw,
          theme.colorScheme.primary,
        ),
      SyncPhase.synced => (
          pendingCount > 0 ? '$pendingCount pendente(s)' : 'Sincronizado',
          LucideIcons.cloudCheck,
          Colors.green.shade700,
        ),
      SyncPhase.offline => (
          'Aguardando conexão',
          LucideIcons.wifiOff,
          Colors.orange.shade700,
        ),
      SyncPhase.error => (
          'Erro na sincronização',
          LucideIcons.triangleAlert,
          theme.colorScheme.error,
        ),
    };

    final shortDevice = ui.config.deviceId.length >= 8
        ? ui.config.deviceId.substring(0, 8)
        : ui.config.deviceId;
    final lastSyncText = ui.config.lastSyncAt == null
        ? 'Nunca sincronizado'
        : DateFormat('dd/MM/yyyy HH:mm', 'pt_BR')
            .format(ui.config.lastSyncAt!.toLocal());

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sincronização opcional (Supabase)',
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Funciona 100% offline sem conta. Ative somente se quiser sincronizar entre dispositivos.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  value: ui.config.enabled,
                  onChanged: ui.isBusy
                      ? null
                      : (v) =>
                          ref.read(syncControllerProvider.notifier).setEnabled(v),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(badgeIcon, size: 15, color: badgeColor),
                  label: Text(
                    badgeLabel,
                    style: theme.textTheme.labelMedium
                        ?.copyWith(color: badgeColor),
                  ),
                ),
                if (shortDevice.isNotEmpty)
                  Text(
                    'Dispositivo: $shortDevice',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                if (ui.config.isSignedIn)
                  Text(
                    'Última sync: $lastSyncText',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            if (ui.isBusy)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: LinearProgressIndicator(),
              ),
            if (ui.statusMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    ui.statusMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: ui.phase == SyncPhase.error
                          ? theme.colorScheme.error
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            if (ui.config.enabled) ...[
              const SizedBox(height: 14),
              const Divider(),
              const SizedBox(height: 12),
              if (ui.config.isSignedIn) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(LucideIcons.userCheck, size: 20),
                  title: Text(ui.config.userEmail ?? 'Conta conectada'),
                  subtitle: Text(
                    'Servidor: ${ui.config.supabaseUrl}\n'
                    'Alterações pendentes na fila: $pendingCount',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: ui.isBusy
                          ? null
                          : () => ref
                              .read(syncControllerProvider.notifier)
                              .syncNow(),
                      icon: const Icon(LucideIcons.refreshCw, size: 16),
                      label: const Text('Sincronizar agora'),
                    ),
                    OutlinedButton.icon(
                      onPressed: ui.isBusy
                          ? null
                          : () => ref
                              .read(syncControllerProvider.notifier)
                              .signOut(),
                      icon: const Icon(LucideIcons.logOut, size: 16),
                      label: const Text('Sair da conta'),
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  'Conecte seu projeto Supabase (aplique supabase/migrations/001_initial_sync_schema.sql antes do primeiro uso).',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _urlController,
                  enabled: !ui.isBusy,
                  decoration: const InputDecoration(
                    labelText: 'URL do projeto Supabase',
                    hintText: 'https://seu-projeto.supabase.co',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _anonKeyController,
                  enabled: !ui.isBusy,
                  decoration: const InputDecoration(
                    labelText: 'Chave pública (Anon Key)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _emailController,
                  enabled: !ui.isBusy,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'E-mail'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passwordController,
                  enabled: !ui.isBusy,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Senha'),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: ui.isBusy ? null : _submitAuth,
                      icon: const Icon(LucideIcons.cloudUpload, size: 16),
                      label: Text(
                        _createAccount
                            ? 'Criar conta e sincronizar'
                            : 'Entrar e sincronizar',
                      ),
                    ),
                    TextButton(
                      onPressed: ui.isBusy
                          ? null
                          : () => setState(
                                () => _createAccount = !_createAccount,
                              ),
                      child: Text(
                        _createAccount
                            ? 'Já tenho conta'
                            : 'Criar nova conta',
                      ),
                    ),
                  ],
                ),
              ],
            ],
            if (ui.recentConflicts.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Divider(),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Conflitos resolvidos automaticamente (${ui.recentConflicts.length})',
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  TextButton(
                    onPressed: () => ref
                        .read(syncControllerProvider.notifier)
                        .clearConflicts(),
                    child: const Text('Limpar'),
                  ),
                ],
              ),
              for (final conflict in ui.recentConflicts.take(5))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '• ${conflict.summary}',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
