import 'dart:async';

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
    this.thumbnailFile,
  });

  final String id;
  final String title;
  final String? thumbnail;
  final int? durationSeconds;

  /// Las vistas tal como las escribe YouTube («47 K visualizaciones»).
  final String? views;

  /// Cuándo se subió («hace 5 días»).
  final String? date;

  /// La miniatura guardada en el teléfono (solo en los vídeos descargados).
  final String? thumbnailFile;

  static AsmrVideo? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], title = raw['title'];
    if (id is! String || title is! String) return null;
    int? number(Object? value) => value is int && value > 0 ? value : null;
    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty ? value : null;
    return AsmrVideo(
      id: id,
      title: title,
      thumbnail: text(raw['thumbnail']),
      durationSeconds: number(raw['duration']),
      views: text(raw['views']),
      date: text(raw['date']),
      thumbnailFile: text(raw['thumbnailFile']),
    );
  }

  /// «47 K visualizaciones • hace 5 días» (lo que haya de las dos cosas).
  String get meta => [?views, ?date].join(' • ');
}

/// Lo que se ve al abrir un vídeo: vistas exactas, fecha y Me gusta.
@immutable
class AsmrDetails {
  const AsmrDetails({this.views, this.date, this.likes});

  final String? views;
  final String? date;

  /// Los Me gusta, abreviados por YouTube («1,5 K»).
  final String? likes;

  /// «50.411 visualizaciones • 21 nov 2026».
  String get meta => [?views, ?date].join(' • ');
}

/// El canal con sus vídeos, del más nuevo al más antiguo.
@immutable
class AsmrChannel {
  const AsmrChannel({
    required this.name,
    this.avatar,
    required this.videos,
    this.next,
  });

  final String name;
  final String? avatar;
  final List<AsmrVideo> videos;

  /// Lo que hay que pedir para la página siguiente; null si ya están todos.
  final String? next;

  bool get hasMore => next != null;

  /// El mismo canal con [more] añadido al final (sin repetir vídeos) y la
  /// página que sigue.
  AsmrChannel append(List<AsmrVideo> more, String? next) {
    final known = {for (final video in videos) video.id};
    return AsmrChannel(
      name: name,
      avatar: avatar,
      videos: [
        ...videos,
        for (final video in more)
          if (known.add(video.id)) video,
      ],
      next: next,
    );
  }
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

  /// Lo cargado hasta ahora (la primera página y las que se fueron pidiendo).
  /// Las pantallas lo escuchan para pintar los vídeos según llegan.
  final state = ValueNotifier<AsmrChannel?>(null);

  Future<AsmrChannel>? _loading;
  Future<void>? _paging;

  /// Una página (~30 vídeos) por petición: la primera llega enseguida y el
  /// resto se pide al desplazarse o al reproducir todo.
  static List<AsmrVideo> _videos(Object? items) => [
    for (final item in (items as List<Object?>? ?? const []))
      ?AsmrVideo.fromMap(item),
  ];

  /// El canal (primera página), con una sola petición aunque lo pidan el
  /// Inicio y la página.
  Future<AsmrChannel> channel() {
    final pending = _loading ??= _load();
    // Si falla se vuelve a intentar la próxima vez, no se guarda el error.
    unawaited(
      pending.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_loading, pending)) _loading = null;
        },
      ),
    );
    return pending;
  }

  /// Vuelve a pedir el canal (tirar para actualizar).
  Future<AsmrChannel> refresh() {
    _loading = null;
    _paging = null;
    pageFailed.value = false;
    return channel();
  }

  Future<AsmrChannel> _load() async {
    final raw = await _channel.invokeMapMethod<String, Object?>('channel', {
      'url': channelUrl,
    });
    final loaded = AsmrChannel(
      name: cleanName(raw?['name'] as String?),
      avatar: raw?['avatar'] as String?,
      videos: _videos(raw?['items']),
      next: raw?['next'] as String?,
    );
    state.value = loaded;
    return loaded;
  }

  /// Pide la página siguiente y la añade a [state]. No hace nada si ya están
  /// todos o si ya hay una petición en curso.
  Future<void> loadMore() {
    final current = state.value;
    if (current == null || !current.hasMore) return Future.value();
    return _paging ??= _page(current.next!).whenComplete(() => _paging = null);
  }

  /// La última página pedida falló: la lista enseña «Reintentar» en vez del
  /// indicador de carga (y no se vuelve a pedir sola en bucle).
  final pageFailed = ValueNotifier<bool>(false);

  Future<void> _page(String token) async {
    pageFailed.value = false;
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('more', {
        'token': token,
      });
      final current = state.value;
      // El canal pudo recargarse mientras tanto: esa página ya no vale.
      if (current == null || current.next != token) {
        debugPrint('asmr_page dropped (token distinto o canal recargado)');
        return;
      }
      final fresh = _videos(raw?['items']);
      state.value = current.append(fresh, raw?['next'] as String?);
      debugPrint(
        'asmr_page applied got=${fresh.length} total=${state.value?.videos.length} '
        'hasMore=${state.value?.hasMore}',
      );
    } on PlatformException catch (error) {
      // La lista se queda como estaba y avisa con «Reintentar».
      debugPrint('asmr_page failed ${error.code}');
      pageFailed.value = true;
    }
  }

  /// Carga todas las páginas que falten (para «Reproducir» y «Aleatorio»).
  Future<AsmrChannel?> loadAll() async {
    // Una página que falla no debe dejar el bucle girando.
    var failures = 0;
    while (state.value?.hasMore ?? false) {
      final before = state.value?.next;
      await loadMore();
      if (state.value?.next == before && ++failures >= 2) break;
    }
    return state.value;
  }

  final _details = <String, Future<AsmrDetails?>>{};

  /// Vistas exactas, fecha y Me gusta de [id]. Se piden una vez por vídeo; si
  /// no se pueden (sin internet) devuelve null y no estorba.
  Future<AsmrDetails?> details(String id) => _details.putIfAbsent(id, () async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('details', {
        'id': id,
      });
      String? text(Object? value) =>
          value is String && value.trim().isNotEmpty ? value : null;
      return AsmrDetails(
        views: text(raw?['views']),
        date: text(raw?['date']),
        likes: text(raw?['likes']),
      );
    } on PlatformException {
      // Para que se vuelva a intentar la próxima vez que se pida.
      unawaited(Future<void>.microtask(() => _details.remove(id)));
      return null;
    }
  });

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
