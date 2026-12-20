import 'package:flutter/foundation.dart';

/// Marcação de timestamp associada a um bloco de vídeo (ex.: `01:30 · Fórmula`).
@immutable
class VideoBookmark {
  const VideoBookmark({
    required this.seconds,
    required this.label,
  });

  final int seconds;
  final String label;

  String get formattedTime => VideoLink.formatTimestamp(seconds);

  Map<String, dynamic> toJson() => {
        'seconds': seconds,
        'label': label,
      };

  static VideoBookmark? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final secs = (raw['seconds'] as num?)?.toInt();
    final text = (raw['label'] as String? ?? '').trim();
    if (secs == null || secs < 0) return null;
    return VideoBookmark(
      seconds: secs,
      label: text.isEmpty ? 'Marcador ${VideoLink.formatTimestamp(secs)}' : text,
    );
  }

  /// Desserializa e ordena cronologicamente uma lista de marcadores.
  static List<VideoBookmark> listFromJson(Object? raw) {
    if (raw is! List) return const [];
    final items = raw
        .map(VideoBookmark.fromJson)
        .whereType<VideoBookmark>()
        .toList()
      ..sort((a, b) => a.seconds.compareTo(b.seconds));
    return items;
  }

  static List<Map<String, dynamic>> listToJson(List<VideoBookmark> items) {
    final sorted = [...items]..sort((a, b) => a.seconds.compareTo(b.seconds));
    return sorted.map((b) => b.toJson()).toList();
  }
}

/// Valida e normaliza links do YouTube e Vimeo para incorporação segura e busca
/// com suporte a timestamps.
@immutable
class VideoLink {
  const VideoLink._(this.provider, this.id, this.seconds, this.privateHash);

  final String provider;
  final String id;
  final int seconds;
  final String? privateHash;

  static VideoLink? parse(String value) {
    var text = value.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) {
      return null;
    }

    final host = uri.host.toLowerCase();
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final time = uri.queryParameters['t'] ??
        uri.queryParameters['start'] ??
        (uri.fragment.startsWith('t=') ? uri.fragment.substring(2) : '');
    final seconds = parseTimestamp(time) ?? 0;

    String? id;
    if (host == 'youtu.be' && parts.length == 1) {
      id = parts.first;
    } else if (const {
      'youtube.com',
      'www.youtube.com',
      'm.youtube.com',
      'www.youtube-nocookie.com',
    }.contains(host)) {
      if (uri.path == '/watch') id = uri.queryParameters['v'];
      if (parts.length == 2 &&
          const {'embed', 'shorts', 'live'}.contains(parts.first)) {
        id = parts.last;
      }
    } else if (const {'vimeo.com', 'www.vimeo.com', 'player.vimeo.com'}
        .contains(host)) {
      if (parts.isEmpty) return null;
      final player = host == 'player.vimeo.com';
      if (player && (parts.length != 2 || parts.first != 'video')) return null;
      if (!player && parts.length > 2) return null;
      id = player ? parts.last : parts.first;
      final hash =
          !player && parts.length == 2 ? parts.last : uri.queryParameters['h'];
      if (!RegExp(r'^\d{1,14}$').hasMatch(id) ||
          (hash != null && !RegExp(r'^[a-zA-Z0-9]{1,64}$').hasMatch(hash))) {
        return null;
      }
      return VideoLink._('Vimeo', id, seconds, hash);
    }

    if (id == null || !RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id)) {
      return null;
    }
    return VideoLink._('YouTube', id, seconds, null);
  }

  /// Aceita formatos `90`, `90s`, `1m30s`, `1h2m3s`, `01:30` ou `1:05:30`.
  /// Retorna `null` quando a entrada não representa um tempo válido.
  static int? parseTimestamp(String raw) {
    final cleaned = raw.trim().toLowerCase();
    if (cleaned.isEmpty) return null;

    if (cleaned.contains(':')) {
      final segments = cleaned.split(':');
      if (segments.length < 2 || segments.length > 3) return null;
      final nums = segments.map(int.tryParse).toList();
      if (nums.any((n) => n == null || n < 0)) return null;
      if (segments.length == 2) {
        final minutes = nums[0]!;
        final secs = nums[1]!;
        if (secs >= 60) return null;
        return (minutes * 60 + secs).clamp(0, 2147483647);
      }
      final hours = nums[0]!;
      final minutes = nums[1]!;
      final secs = nums[2]!;
      if (minutes >= 60 || secs >= 60) return null;
      return (hours * 3600 + minutes * 60 + secs).clamp(0, 2147483647);
    }

    final plain = int.tryParse(cleaned);
    if (plain != null) {
      return plain < 0 ? null : plain.clamp(0, 2147483647);
    }

    final match = RegExp(r'^(?:(\d{1,6})h)?(?:(\d{1,7})m)?(?:(\d{1,8})s)?$')
        .firstMatch(cleaned);
    if (match == null ||
        (match[1] == null && match[2] == null && match[3] == null)) {
      return null;
    }
    int part(int i) => int.tryParse(match[i] ?? '') ?? 0;
    return (part(1) * 3600 + part(2) * 60 + part(3)).clamp(0, 2147483647);
  }

  /// Formata segundos em `mm:ss` (ou `h:mm:ss` acima de 1 hora).
  static String formatTimestamp(int totalSeconds) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = clamped ~/ 3600;
    final minutes = (clamped % 3600) ~/ 60;
    final secs = clamped % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = secs.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  VideoLink withSeconds(int newSeconds) => VideoLink._(
        provider,
        id,
        newSeconds.clamp(0, 2147483647),
        privateHash,
      );

  Uri get watch => watchAt(seconds);

  Uri watchAt(int targetSeconds) {
    final s = targetSeconds.clamp(0, 2147483647);
    return provider == 'YouTube'
        ? Uri.https(
            'www.youtube.com',
            '/watch',
            {'v': id, if (s > 0) 't': '${s}s'},
          )
        : Uri.parse(
            'https://vimeo.com/$id'
            '${privateHash == null ? '' : '/$privateHash'}'
            '${s > 0 ? '#t=${s}s' : ''}',
          );
  }

  Uri get embed => embedAt(seconds);

  /// Miniatura pública para exibição rápida no card (disponível para YouTube).
  Uri? get thumbnailUri => provider == 'YouTube'
      ? Uri.https('i.ytimg.com', '/vi/$id/hqdefault.jpg')
      : null;

  Uri embedAt(int targetSeconds, {bool autoplay = false}) {
    final s = targetSeconds.clamp(0, 2147483647);
    if (provider == 'YouTube') {
      return Uri.https(
        'www.youtube-nocookie.com',
        '/embed/$id',
        {
          'playsinline': '1',
          'rel': '0',
          'modestbranding': '1',
          if (s > 0) 'start': '$s',
          if (autoplay) 'autoplay': '1',
        },
      );
    }
    return Uri.https(
      'player.vimeo.com',
      '/video/$id',
      {
        if (privateHash != null) 'h': privateHash!,
        'dnt': '1',
        if (autoplay) 'autoplay': '1',
      },
    ).replace(fragment: s > 0 ? 't=${s}s' : null);
  }
}
