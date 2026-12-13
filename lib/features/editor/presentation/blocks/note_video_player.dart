import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';

import '../../application/video_link.dart';

/// Player incorporado para YouTube e Vimeo via WebView, com atualização direta
/// ao saltar para marcações de timestamp e fallback seguro por plataforma.
class NoteVideoPlayer extends StatefulWidget {
  const NoteVideoPlayer({
    super.key,
    required this.link,
    this.autoplay = false,
    this.onOpenExternal,
  });

  final VideoLink link;
  final bool autoplay;
  final VoidCallback? onOpenExternal;

  @override
  State<NoteVideoPlayer> createState() => _NoteVideoPlayerState();
}

class _NoteVideoPlayerState extends State<NoteVideoPlayer> {
  static Future<WebViewEnvironment>? _windowsEnvironment;
  late final Future<WebViewEnvironment?> _environment = _initEnvironment();
  InAppWebViewController? _controller;
  bool _failed = false;

  static bool get _supportsEmbeddedWebView =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;

  Uri get _embedUri => widget.link.embedAt(
        widget.link.seconds,
        autoplay: widget.autoplay,
      );

  URLRequest _buildRequest(Uri uri) => URLRequest(
        url: WebUri(uri.toString()),
        headers: const {'Referer': 'https://com.example.study_notes/'},
      );

  Future<WebViewEnvironment?> _initEnvironment() async {
    if (!Platform.isWindows) return null;
    final dir = await getApplicationSupportDirectory();
    try {
      return await (_windowsEnvironment ??= WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: '${dir.path}/video-webview',
        ),
      ));
    } catch (_) {
      _windowsEnvironment = null;
      rethrow;
    }
  }

  @override
  void didUpdateWidget(covariant NoteVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldUri = oldWidget.link.embedAt(
      oldWidget.link.seconds,
      autoplay: oldWidget.autoplay,
    );
    final nextUri = _embedUri;
    if (oldUri != nextUri) {
      _failed = false;
      final ctrl = _controller;
      if (ctrl != null) {
        unawaited(ctrl.loadUrl(urlRequest: _buildRequest(nextUri)));
      }
    }
  }

  void _retry() {
    setState(() => _failed = false);
    final ctrl = _controller;
    if (ctrl != null) {
      unawaited(ctrl.loadUrl(urlRequest: _buildRequest(_embedUri)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_supportsEmbeddedWebView) {
      return _PlayerFallback(
        message: 'Player incorporado indisponível nesta plataforma.',
        onOpenExternal: widget.onOpenExternal,
      );
    }

    return FutureBuilder<WebViewEnvironment?>(
      future: _environment,
      builder: (context, snapshot) {
        if (_failed || snapshot.hasError) {
          return _PlayerFallback(
            message:
                'Não foi possível carregar o player. Confira a conexão ou abra no navegador.',
            onRetry: _retry,
            onOpenExternal: widget.onOpenExternal,
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return InAppWebView(
          webViewEnvironment: snapshot.data,
          initialUrlRequest: _buildRequest(_embedUri),
          initialSettings: InAppWebViewSettings(
            allowsInlineMediaPlayback: true,
            mediaPlaybackRequiresUserGesture: !widget.autoplay,
            javaScriptEnabled: true,
            allowFileAccess: false,
            allowContentAccess: false,
            useShouldOverrideUrlLoading: true,
          ),
          onWebViewCreated: (controller) => _controller = controller,
          shouldOverrideUrlLoading: (_, action) async {
            final uri = action.request.url;
            if (!action.isForMainFrame) return NavigationActionPolicy.ALLOW;
            return uri?.scheme == 'https' && uri?.host == _embedUri.host
                ? NavigationActionPolicy.ALLOW
                : NavigationActionPolicy.CANCEL;
          },
          onReceivedError: (_, request, error) {
            if (request.isForMainFrame == true && mounted) {
              setState(() => _failed = true);
            }
          },
        );
      },
    );
  }
}

class _PlayerFallback extends StatelessWidget {
  const _PlayerFallback({
    required this.message,
    this.onRetry,
    this.onOpenExternal,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenExternal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            LucideIcons.videoOff,
            size: 28,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              if (onRetry != null)
                OutlinedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(LucideIcons.refreshCw, size: 14),
                  label: const Text('Tentar novamente'),
                ),
              if (onOpenExternal != null)
                FilledButton.tonalIcon(
                  onPressed: onOpenExternal,
                  icon: const Icon(Icons.open_in_new, size: 14),
                  label: const Text('Abrir no navegador'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
