import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Un vídeo del canal de ASMR.
@immutable
class AsmrVideo {
  const AsmrVideo({
    required this.id,
    required this.title,
    this.thumbnail,
    this.durationSeconds,
    this.views,
    this.date,
  });

  final String id;
  final String title;
  final String? thumbnail;
  final int? durationSeconds;
  final int? views;
  final String? date;

  static AsmrVideo? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], title = raw['title'];
    if (id is! String || title is! String) return null;
    int? number(Object? value) => value is int && value > 0 ? value : null;
    return AsmrVideo(
      id: id,
      title: title,
      thumbnail: raw['thumbnail'] as String?,
      durationSeconds: number(raw['duration']),
      views: number(raw['views']),
      date: raw['date'] as String?,
    );
  }
}

/// El canal con sus vídeos, del más nuevo al más antiguo.
@immutable
class AsmrChannel {
  const AsmrChannel({required this.name, this.avatar, required this.videos});

  final String name;
  final String? avatar;
  final List<AsmrVideo> videos;
}

/// El mp4 de un vídeo, listo para `video_player`.
@immutable
class AsmrStream {
  const AsmrStream({
    required this.url,
    required this.height,
    required this.userAgent,
    this.dash = false,
  });

  final Uri url;
  final int height;
  final String userAgent;

  /// Un manifiesto DASH (vídeo y audio por separado) en vez de un mp4 suelto.
  final bool dash;
}

/// Lista los vídeos del canal y resuelve su mp4 en el teléfono (NewPipe, el
/// mismo extractor que el audio): no pasa por ningún servidor de Mysic.
class AsmrClient {
  AsmrClient._();

  static final instance = AsmrClient._();

  static const _channel = MethodChannel('com.mysic/asmr');

  /// El canal de la sección. Sus vídeos son mp4 de YouTube.
  static const channelUrl = 'https://www.youtube.com/@KaoriIno';

  /// La sección completa (Inicio y «Ver todo»): se pide una vez.
  static const limit = 60;

  Future<AsmrChannel>? _loading;

  /// El canal, con una sola petición aunque lo pidan el Inicio y la página.
  Future<AsmrChannel> channel() {
    final pending = _loading ??= _load();
    // Si falla se vuelve a intentar la próxima vez, no se guarda el error.
    pending.catchError((Object _) {
      if (identical(_loading, pending)) _loading = null;
      return const AsmrChannel(name: '', videos: []);
    });
    return pending;
  }

  /// Vuelve a pedir el canal (tirar para actualizar).
  Future<AsmrChannel> refresh() {
    _loading = null;
    return channel();
  }

  Future<AsmrChannel> _load() async {
    final raw = await _channel.invokeMapMethod<String, Object?>('channel', {
      'url': channelUrl,
      'limit': limit,
    });
    final videos = [
      for (final item in (raw?['items'] as List<Object?>? ?? const []))
        ?AsmrVideo.fromMap(item),
    ];
    return AsmrChannel(
      name: cleanName(raw?['name'] as String?),
      avatar: raw?['avatar'] as String?,
      videos: videos,
    );
  }

  Future<AsmrStream> stream(String id) async {
    final raw = await _channel.invokeMapMethod<String, Object?>('stream', {
      'id': id,
    });
    final url = Uri.tryParse(raw?['url'] as String? ?? '');
    final dash = raw?['dash'] == true;
    // El manifiesto DASH lo sirve el propio teléfono (127.0.0.1); un mp4
    // suelto, YouTube por https.
    final valid =
        url != null && (dash ? url.host == '127.0.0.1' : url.scheme == 'https');
    if (!valid) {
      throw PlatformException(code: 'ASMR_FAILED', message: 'Sin vídeo');
    }
    return AsmrStream(
      url: url,
      height: raw?['height'] as int? ?? 0,
      userAgent: raw?['userAgent'] as String? ?? '',
      dash: dash,
    );
  }
}

/// El nombre sin adornos («❤️《Kaori Ino》❤️» → «Kaori Ino»); si no queda nada,
/// el original.
@visibleForTesting
String cleanName(String? raw) {
  final original = raw?.trim() ?? '';
  final plain = original
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s._-]', unicode: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (plain.isNotEmpty) return plain;
  return original.isEmpty ? 'ASMR' : original;
}

/// «1:05:09» o «4:20».
String asmrDuration(int? seconds) {
  if (seconds == null) return '';
  final h = seconds ~/ 3600, m = seconds % 3600 ~/ 60, s = seconds % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}
