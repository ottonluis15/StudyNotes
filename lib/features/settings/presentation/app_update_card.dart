import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

/// Versão exibida na tela de Configurações e comparada com as Releases do GitHub.
const String kAppVersion = '1.8.0';
const String kGithubLatestReleaseApi =
    'https://api.github.com/repos/ottonluis15/StudyNotes/releases/latest';
const String kGithubReleasesPage =
    'https://github.com/ottonluis15/StudyNotes/releases';

/// Compara duas versões semânticas (ex.: `v1.8.0` vs `1.7.2+10`).
/// Retorna `> 0` se [a] > [b], `< 0` se [a] < [b], ou `0` se iguais.
int compareSemver(String a, String b) {
  List<int> parse(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
    final parts = cleaned.split('.');
    return [
      for (var i = 0; i < 3; i++)
        i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
    ];
  }

  final pa = parse(a);
  final pb = parse(b);
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
  }
  return 0;
}

/// Seleciona o link direto de download mais adequado para a plataforma a partir
/// da resposta JSON da API de Releases do GitHub.
String? pickReleaseDownloadUrl(
  Map<String, dynamic> releaseJson, {
  required bool isAndroid,
  required bool isWindows,
}) {
  final rawAssets = releaseJson['assets'];
  if (rawAssets is List) {
    final assets = rawAssets.whereType<Map>();
    if (isAndroid) {
      for (final a in assets) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name.contains('universal') && name.endsWith('.apk')) {
          return a['browser_download_url'] as String?;
        }
      }
      for (final a in assets) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name.endsWith('.apk')) {
          return a['browser_download_url'] as String?;
        }
      }
    } else if (isWindows) {
      for (final a in assets) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name.contains('setup') && name.endsWith('.exe')) {
          return a['browser_download_url'] as String?;
        }
      }
      for (final a in assets) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name.endsWith('.exe')) {
          return a['browser_download_url'] as String?;
        }
      }
    }
  }
  return releaseJson['html_url'] as String?;
}

/// Cartão em Configurações para verificar e baixar novas versões direto do
/// GitHub Releases (permitindo atualizar por cima sem perder dados locais).
class AppUpdateCard extends StatefulWidget {
  const AppUpdateCard({super.key});

  @override
  State<AppUpdateCard> createState() => _AppUpdateCardState();
}

class _AppUpdateCardState extends State<AppUpdateCard> {
  bool _checking = false;
  String? _statusMessage;
  String? _availableVersion;
  String? _downloadUrl;
  bool _isError = false;

  Future<void> _checkUpdates() async {
    setState(() {
      _checking = true;
      _statusMessage = null;
      _availableVersion = null;
      _downloadUrl = null;
      _isError = false;
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(kGithubLatestReleaseApi));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'CadernoDeEstudos/$kAppVersion');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Resposta inválida');
      }
      final tag = (decoded['tag_name'] as String? ?? '').trim();
      if (tag.isEmpty) {
        throw const FormatException('Versão não informada');
      }

      if (!mounted) return;
      if (compareSemver(tag, kAppVersion) > 0) {
        setState(() {
          _availableVersion = tag;
          _downloadUrl = pickReleaseDownloadUrl(
                decoded,
                isAndroid: Platform.isAndroid,
                isWindows: Platform.isWindows,
              ) ??
              kGithubReleasesPage;
          _statusMessage = 'Nova versão $tag disponível para atualização.';
        });
      } else {
        setState(() {
          _statusMessage = 'Você já está usando a versão mais recente (v$kAppVersion).';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isError = true;
        _statusMessage =
            'Não foi possível verificar agora. Confira sua conexão com a internet.';
      });
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível abrir o link de download.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.packageCheck, size: 19),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Versão instalada: v$kAppVersion',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'As atualizações preservam suas notas, pastas e desenhos localmente.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _statusMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _isError
                      ? scheme.error
                      : (_availableVersion != null
                          ? scheme.primary
                          : scheme.onSurfaceVariant),
                  fontWeight:
                      _availableVersion != null ? FontWeight.w600 : null,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _checking ? null : () => unawaited(_checkUpdates()),
                  icon: _checking
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(LucideIcons.refreshCw, size: 15),
                  label: Text(
                    _checking ? 'Verificando...' : 'Verificar atualizações',
                  ),
                ),
                if (_availableVersion != null && _downloadUrl != null)
                  FilledButton.icon(
                    onPressed: () => unawaited(_openUrl(_downloadUrl!)),
                    icon: const Icon(LucideIcons.download, size: 15),
                    label: Text('Baixar $_availableVersion'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
