import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'asmr_client.dart';

/// Cómo va la descarga de un vídeo.
enum AsmrDownloadPhase { queued, resolving, downloading, failed }

@immutable
class AsmrDownloadState {
  const AsmrDownloadState(this.phase, {this.done = 0, this.total = 0});

  final AsmrDownloadPhase phase;
  final int done;
  final int total;

  /// De 0 a 1; null mientras no se sabe el tamaño.
  double? get fraction => total > 0 ? (done / total).clamp(0.0, 1.0) : null;
}

/// Los vídeos de ASMR guardados en el teléfono y los que se están bajando. La
/// descarga la hace la capa nativa (sin límite de duración ni de tamaño); aquí
/// solo se pide, se sigue su avance y se sabe qué hay guardado.
class AsmrDownloads extends ChangeNotifier {
  AsmrDownloads._();

  static final instance = AsmrDownloads._();

  static const _channel = MethodChannel('com.mysic/asmr');

  /// Lo guardado, del más reciente al más antiguo.
  List<AsmrVideo> saved = const [];
  final Map<String, AsmrDownloadState> active = {};

  Timer? _poll;
  bool _loaded = false;

  bool isSaved(String id) => saved.any((video) => video.id == id);

  /// La ficha guardada de [id] (con la ruta de su miniatura local), si hay.
  AsmrVideo? savedVideo(String id) {
    for (final video in saved) {
      if (video.id == id) return video;
    }
    return null;
  }

  AsmrDownloadState? stateOf(String id) => active[id];

  /// Lee lo guardado (una vez; las demás veces solo si [force]).
  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    _loaded = true;
    try {
      final raw = await _channel.invokeListMethod<Object?>('downloads');
      saved = [
        for (final item in raw ?? const <Object?>[]) ?AsmrVideo.fromMap(item),
      ];
      notifyListeners();
    } on PlatformException {
      // Sin la capa nativa (pruebas) no hay nada guardado.
    } on MissingPluginException {
      // Idem.
    }
  }

  final _waiters = <String, Completer<bool>>{};

  /// Empieza a bajar [video] (si no está ya) y sigue su avance. Devuelve cuando
  /// termina: true si quedó guardado, false si falló o se canceló.
  Future<bool> download(AsmrVideo video, {required String channelName}) async {
    if (isSaved(video.id)) return true;
    final running = _waiters[video.id];
    if (running != null) return running.future;
    final waiter = _waiters[video.id] = Completer<bool>();
    active[video.id] = const AsmrDownloadState(AsmrDownloadPhase.queued);
    notifyListeners();
    try {
      await _channel.invokeMethod<void>('download', {
        'id': video.id,
        'title': video.title,
        'date': video.date,
        'views': video.views,
        'thumbnail': video.thumbnail,
        'channel': channelName,
        'duration': video.durationSeconds ?? 0,
      });
      _startPolling();
    } on Object {
      active.remove(video.id);
      _waiters.remove(video.id);
      notifyListeners();
      rethrow;
    }
    return waiter.future;
  }

  /// Cancela la descarga en curso de [id].
  Future<void> cancel(String id) async {
    try {
      await _channel.invokeMethod<void>('cancelDownload', {'id': id});
    } on Object {
      // Si ya terminó, no hay nada que cancelar.
    }
  }

  /// Quita lo guardado de [id] (los dos archivos y su ficha).
  Future<void> remove(String id) async {
    try {
      await _channel.invokeMethod<void>('deleteDownload', {'id': id});
    } on Object {
      return;
    }
    saved = [
      for (final video in saved)
        if (video.id != id) video,
    ];
    active.remove(id);
    notifyListeners();
  }

  void _startPolling() {
    _poll ??= Timer.periodic(
      const Duration(milliseconds: 700),
      (_) => unawaited(_refresh()),
    );
  }

  Future<void> _refresh() async {
    Map<String, Object?>? raw;
    try {
      raw = await _channel.invokeMapMethod<String, Object?>('downloadProgress');
    } on Object {
      return;
    }
    final now = <String, AsmrDownloadState>{};
    var finished = false;
    for (final entry in (raw ?? const <String, Object?>{}).entries) {
      final value = entry.value;
      if (value is! Map) continue;
      final status = value['status'];
      final phase = switch (status) {
        'queued' => AsmrDownloadPhase.queued,
        'resolving' => AsmrDownloadPhase.resolving,
        'downloading' => AsmrDownloadPhase.downloading,
        'failed' => AsmrDownloadPhase.failed,
        _ => null,
      };
      if (status == 'done') finished = true;
      if (phase == null) continue;
      now[entry.key] = AsmrDownloadState(
        phase,
        done: (value['done'] as num?)?.toInt() ?? 0,
        total: (value['total'] as num?)?.toInt() ?? 0,
      );
    }
    // Lo que dejó de estar en curso o terminó: se vuelve a leer lo guardado.
    final ended = active.keys.any((id) => !now.containsKey(id));
    active
      ..clear()
      ..addAll(now);
    if (finished || ended) await load(force: true);
    // Quien esperaba una descarga que terminó recibe cómo acabó.
    for (final id in _waiters.keys.toList()) {
      if (!active.containsKey(id)) {
        _waiters.remove(id)?.complete(isSaved(id));
      }
    }
    notifyListeners();
    if (active.isEmpty) {
      _poll?.cancel();
      _poll = null;
    }
  }
}
