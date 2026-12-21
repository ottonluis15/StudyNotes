import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../application/video_link.dart';

/// Abre o player de vídeo em um modal limpo fora do `InteractiveViewer`,
/// garantindo reprodução e controles sem distorção de zoom no Android e Desktop.
Future<void> showVideoPlayerModal(
  BuildContext context, {
  required VideoLink link,
  VoidCallback? onOpenExternal,
}) async {
  final isCompact = Breakpoints.isCompact(context);
  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: EdgeInsets.all(isCompact ? 12 : 32),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  const Icon(LucideIcons.video, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      link.seconds > 0
                          ? '${link.provider} · ${VideoLink.formatTimestamp(link.seconds)}'
                          : link.provider,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  if (onOpenExternal != null)
                    IconButton(
                      tooltip: 'Abrir no navegador',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.open_in_new, size: 18),
                      onPressed: onOpenExternal,
                    ),
                  IconButton(
                    tooltip: 'Fechar player',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 19),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            AspectRatio(
              aspectRatio: 16 / 9,
              child: NoteVideoPlayer(
                link: link,
                autoplay: true,
                onOpenExternal: onOpenExternal,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Player incorporado para YouTube e Vimeo via WebView, servindo uma página
/// HTML pai em origem virtual HTTPS (`https://com.ottonluis15.studynotes/player.html`)
/// via `shouldInterceptRequest` no Android e Windows WebView2, com `<iframe>`
/// usando `referrerpolicy="strict-origin-when-cross-origin"`, `origin` e
/// User-Agent limpo no Android para evitar Erro 153 (Windows) e Erro 152-4 (Android).
class NoteVideoPlayer extends StatefulWidget {
  const NoteVideoPlayer({
    super.key,
    required this.link,
    this.autoplay = false,
    this.onOpenExternal,
  });

  static const String appHost = 'com.ottonluis15.studynotes';
  static const String appOrigin = 'https://$appHost';
  static const String appReferer = '$appOrigin/';
  static const String androidChromeUserAgent =
      'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  /// Gera a URI usada no `src` do `<iframe>` dentro do player embarcado.
  /// Para YouTube usa `www.youtube.com/embed` com `origin`, `widget_referrer`
  /// e `enablejsapi=1` para compatibilidade com Android WebView e WebView2.
  static Uri buildIframeUri(VideoLink link, {bool autoplay = false}) {
    final s = link.seconds.clamp(0, 2147483647);
    if (link.provider == 'YouTube') {
      return Uri.https(
        'www.youtube.com',
        '/embed/${link.id}',
        {
          'playsinline': '1',
          'rel': '0',
          'modestbranding': '1',
          'enablejsapi': '1',
          'origin': appOrigin,
          'widget_referrer': appReferer,
          if (s > 0) 'start': '$s',
          if (autoplay) 'autoplay': '1',
        },
      );
    }
    return link.embedAt(s, autoplay: autoplay);
  }

  /// Monta o HTML5 da página pai contendo o `<iframe>` sem `loading="lazy"` e
  /// com política `strict-origin-when-cross-origin`.
  static String buildEmbedHtml(VideoLink link, {bool autoplay = false}) {
    final escapedUrl = const HtmlEscape(HtmlEscapeMode.attribute)
        .convert(buildIframeUri(link, autoplay: autoplay).toString());
    return '''<!DOCTYPE html>
<html lang="pt-BR">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <style>
    html, body {
      margin: 0;
      padding: 0;
      width: 100%;
      height: 100%;
      background: #000;
      overflow: hidden;
    }
    iframe {
      position: absolute;
      inset: 0;
      width: 100%;
      height: 100%;
      border: 0;
    }
  </style>
</head>
<body>
  <iframe
    src="$escapedUrl"
    title="Player de vídeo"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share; fullscreen"
    referrerpolicy="strict-origin-when-cross-origin"
    allowfullscreen>
  </iframe>
</body>
</html>''';
  }

  /// Resposta HTTP sintética servida via `shouldInterceptRequest` para dar ao
  /// WebView uma origem `https://` real com header `Referrer-Policy`.
  static WebResourceResponse buildVirtualPageResponse(
    VideoLink link, {
    bool autoplay = false,
  }) =>
      WebResourceResponse(
        contentType: 'text/html',
        contentEncoding: 'utf-8',
        statusCode: 200,
        reasonPhrase: 'OK',
        headers: const {
          'Referrer-Policy': 'strict-origin-when-cross-origin',
          'Cache-Control': 'no-store',
        },
        data: utf8.encode(buildEmbedHtml(link, autoplay: autoplay)),
      );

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

  static const Set<String> _allowedHosts = {
    NoteVideoPlayer.appHost,
    'youtube.com',
    'www.youtube.com',
    'm.youtube.com',
    'www.youtube-nocookie.com',
    'youtu.be',
    'vimeo.com',
    'www.vimeo.com',
    'player.vimeo.com',
  };

  int _loadNonce = 0;
  late final URLRequest _initialVirtualRequest = _nextVirtualRequest();

  bool get _usesVirtualHost => Platform.isAndroid || Platform.isWindows;

  static bool get _supportsEmbeddedWebView =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;

  URLRequest _nextVirtualRequest() => URLRequest(
        url: WebUri('${NoteVideoPlayer.appOrigin}/player.html?v=${++_loadNonce}'),
      );

  void _reloadPlayer(InAppWebViewController ctrl) {
    if (_usesVirtualHost) {
      unawaited(ctrl.loadUrl(urlRequest: _nextVirtualRequest()));
    } else {
      final base = WebUri(NoteVideoPlayer.appReferer);
      unawaited(
        ctrl.loadData(
          data: NoteVideoPlayer.buildEmbedHtml(
            widget.link,
            autoplay: widget.autoplay,
          ),
          baseUrl: base,
          historyUrl: base,
        ),
      );
    }
  }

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
    final oldUri = NoteVideoPlayer.buildIframeUri(
      oldWidget.link,
      autoplay: oldWidget.autoplay,
    );
    final nextUri = NoteVideoPlayer.buildIframeUri(
      widget.link,
      autoplay: widget.autoplay,
    );
    if (oldUri != nextUri) {
      _failed = false;
      final ctrl = _controller;
      if (ctrl != null) {
        _reloadPlayer(ctrl);
      }
    }
  }

  void _retry() {
    setState(() => _failed = false);
    final ctrl = _controller;
    if (ctrl != null) {
      _reloadPlayer(ctrl);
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
          initialUrlRequest: _usesVirtualHost ? _initialVirtualRequest : null,
          initialData: _usesVirtualHost
              ? null
              : InAppWebViewInitialData(
                  data: NoteVideoPlayer.buildEmbedHtml(
                    widget.link,
                    autoplay: widget.autoplay,
                  ),
                  baseUrl: WebUri(NoteVideoPlayer.appReferer),
                  historyUrl: WebUri(NoteVideoPlayer.appReferer),
                ),
          initialSettings: InAppWebViewSettings(
            allowsInlineMediaPlayback: true,
            mediaPlaybackRequiresUserGesture: !widget.autoplay,
            javaScriptEnabled: true,
            domStorageEnabled: true,
            thirdPartyCookiesEnabled: true,
            databaseEnabled: true,
            allowFileAccess: false,
            allowContentAccess: false,
            useShouldOverrideUrlLoading: true,
            useShouldInterceptRequest: _usesVirtualHost,
            useHybridComposition: true,
            mixedContentMode: MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE,
            userAgent: Platform.isAndroid
                ? NoteVideoPlayer.androidChromeUserAgent
                : null,
          ),
          onWebViewCreated: (controller) => _controller = controller,
          shouldInterceptRequest: (_, request) async {
            if (_usesVirtualHost &&
                request.url.host.toLowerCase() == NoteVideoPlayer.appHost &&
                request.url.path == '/player.html') {
              return NoteVideoPlayer.buildVirtualPageResponse(
                widget.link,
                autoplay: widget.autoplay,
              );
            }
            return null;
          },
          shouldOverrideUrlLoading: (_, action) async {
            final uri = action.request.url;
            if (!action.isForMainFrame) return NavigationActionPolicy.ALLOW;
            if (uri == null) return NavigationActionPolicy.ALLOW;
            if (uri.scheme == 'about' || uri.scheme == 'data') {
              return NavigationActionPolicy.ALLOW;
            }
            return uri.scheme == 'https' &&
                    _allowedHosts.contains(uri.host.toLowerCase())
                ? NavigationActionPolicy.ALLOW
                : NavigationActionPolicy.CANCEL;
          },
          onReceivedError: (_, request, error) {
            if (request.isForMainFrame == true && mounted) {
              setState(() => _failed = true);
            }
          },
          onReceivedHttpError: (_, request, response) {
            if (request.isForMainFrame == true &&
                (response.statusCode ?? 200) >= 400 &&
                mounted) {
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
