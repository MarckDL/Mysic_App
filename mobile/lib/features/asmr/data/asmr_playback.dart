import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../playback/application/track_playback_controller.dart';
import '../../playback/domain/track_audio_engine.dart' show TrackAudioPhase;
import 'asmr_client.dart';

/// El vídeo que suena, único para toda la app. Vive fuera de las pantallas: la
/// pantalla grande puede minimizarse a la barra de abajo y el vídeo sigue sonando
/// mientras se navega por las demás secciones.
///
/// Avisa (a quien lo escuche) cuando cambia lo estructural: otro vídeo, carga,
/// error, abierto o cerrado. El avance del vídeo no pasa por aquí: lo escuchan
/// directamente quienes lo pintan, en [video].
class AsmrPlayback extends ChangeNotifier {
  AsmrPlayback._();

  static final instance = AsmrPlayback._();

  static const _screen = MethodChannel('com.mysic/screen');

  /// Lo que se reproduce y por dónde va. Crece sola: al acercarse al final se
  /// piden más páginas del canal.
  List<AsmrVideo> videos = const [];
  int index = 0;

  VideoPlayerController? video;
  Object? error;
  bool loading = false;

  /// La pantalla grande está abierta (la barra de abajo se esconde).
  bool expanded = false;

  int _generation = 0;
  bool _ended = false;
  bool _keepOn = false;
  TrackPlaybackController? _music;

  /// La persona quiere que el vídeo suene (lo puso en marcha y no lo pausó).
  /// Si otra app lo para un momento (un audio de WhatsApp), esto es lo que
  /// permite reanudarlo cuando termina; si lo pausó la persona, no se reanuda.
  bool _wantPlaying = false;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  bool _listeningInterruptions = false;

  bool get active => videos.isNotEmpty;
  AsmrVideo? get current => active ? videos[index] : null;
  bool get playing => video?.value.isPlaying ?? false;
  bool get hasPrevious => index > 0;
  bool get hasNext => index + 1 < videos.length;

  /// Empieza [list] por el vídeo [at]. Pausa la música, y si luego se pone
  /// música, pausa el vídeo.
  Future<void> open(
    List<AsmrVideo> list,
    int at, {
    TrackPlaybackController? music,
  }) {
    videos = list;
    _watchMusic(music);
    _listenInterruptions();
    unawaited(music?.pause());
    return jump(at);
  }

  /// ExoPlayer pausa el vídeo solo cuando otra app pide el audio, pero no
  /// siempre lo reanuda cuando lo devuelve (Mysic comparte el foco de audio con
  /// el servicio de reproducción). Al volver el foco, si el vídeo debería estar
  /// sonando y está parado, se reanuda. No se pausa nada al empezar la
  /// interrupción: eso ya lo hace el sistema, y pausar de más pararía el vídeo
  /// en el momento en que él mismo toma el foco al empezar.
  void _listenInterruptions() {
    if (_listeningInterruptions) return;
    _listeningInterruptions = true;
    unawaited(
      AudioSession.instance
          .then((session) {
            _interruptions = session.interruptionEventStream.listen(
              _onInterruption,
            );
          })
          .catchError((Object _) {
            // Sin sesión de audio (pruebas) el sistema sigue haciendo lo suyo.
            _listeningInterruptions = false;
          }),
    );
  }

  void _onInterruption(AudioInterruptionEvent event) {
    if (event.begin || event.type != AudioInterruptionType.pause) return;
    final controller = video;
    if (!_wantPlaying ||
        controller == null ||
        loading ||
        _ended ||
        !controller.value.isInitialized ||
        controller.value.isPlaying) {
      return;
    }
    // La música no suena mientras el vídeo manda: si la persona la puso en
    // marcha entretanto, esa decisión es más reciente.
    if (_music?.phase == TrackAudioPhase.playing) return;
    unawaited(controller.play());
  }

  void _watchMusic(TrackPlaybackController? music) {
    if (identical(_music, music)) return;
    _music?.removeListener(_musicChanged);
    _music = music?..addListener(_musicChanged);
  }

  void _musicChanged() {
    final controller = video;
    if (_music?.phase == TrackAudioPhase.playing &&
        controller != null &&
        controller.value.isPlaying) {
      _wantPlaying = false;
      unawaited(controller.pause());
    }
  }

  /// Marca la pantalla grande como abierta o cerrada. Se llama al terminar el
  /// fotograma: se invoca desde `initState`/`dispose` y avisar en medio de la
  /// construcción de otros widgets no es válido.
  void setExpanded(bool value) {
    if (expanded == value) return;
    expanded = value;
    notifyListeners();
  }

  /// Reproduce el vídeo [at] de la lista.
  Future<void> jump(int at) async {
    if (at < 0 || at >= videos.length) return;
    final generation = ++_generation;
    final previous = video;
    previous?.removeListener(_tick);
    index = at;
    video = null;
    error = null;
    loading = true;
    _ended = false;
    notifyListeners();
    unawaited(previous?.dispose());
    unawaited(_extend());
    // Para medir: cuánto tarda en resolverse, en abrirse y en estar listo (se
    // ve en logcat como `asmr_player`).
    final timer = Stopwatch()..start();
    VideoPlayerController? controller;
    try {
      final stream = await AsmrClient.instance.stream(videos[at].id);
      final resolvedMs = timer.elapsedMilliseconds;
      if (generation != _generation) return;
      controller = VideoPlayerController.networkUrl(
        stream.url,
        formatHint: stream.dash ? VideoFormat.dash : null,
        httpHeaders: {
          if (stream.userAgent.isNotEmpty) 'User-Agent': stream.userAgent,
        },
        videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
      );
      await controller.initialize();
      if (generation != _generation) {
        unawaited(controller.dispose());
        return;
      }
      controller.addListener(_tick);
      video = controller;
      loading = false;
      notifyListeners();
      _wantPlaying = true;
      unawaited(controller.play());
      debugPrint(
        'asmr_player resolveMs=$resolvedMs readyMs=${timer.elapsedMilliseconds} '
        'height=${stream.height} dash=${stream.dash}',
      );
    } on Object catch (e) {
      if (controller != null) unawaited(controller.dispose());
      if (generation != _generation) return;
      error = e;
      loading = false;
      notifyListeners();
    }
  }

  Future<void> next() => jump(index + 1);

  Future<void> previous() => jump(index - 1);

  Future<void> retry() => jump(index);

  void togglePlay() {
    final controller = video;
    if (controller == null) return;
    if (controller.value.isPlaying) {
      _wantPlaying = false;
      unawaited(controller.pause());
      return;
    }
    _wantPlaying = true;
    if (_ended) {
      _ended = false;
      unawaited(controller.seekTo(Duration.zero));
    }
    // Al volver a darle a reproducir, la música (si sonaba) se pausa.
    unawaited(_music?.pause());
    unawaited(controller.play());
  }

  /// Con pocos vídeos por delante, trae la página siguiente del canal y la
  /// añade a la lista (una lista ya completa, p. ej. aleatoria, no tiene nada
  /// que pedir).
  Future<void> _extend() async {
    if (index < videos.length - 3) return;
    final client = AsmrClient.instance;
    if (!(client.state.value?.hasMore ?? false)) return;
    await client.loadMore();
    final all = client.state.value?.videos;
    if (all == null || !active) return;
    final known = {for (final video in videos) video.id};
    final fresh = [
      for (final video in all)
        if (!known.contains(video.id)) video,
    ];
    if (fresh.isEmpty) return;
    videos = [...videos, ...fresh];
    notifyListeners();
  }

  bool _wasPlaying = false;

  void _tick() {
    final value = video?.value;
    if (value == null) return;
    // La pantalla se queda encendida solo mientras el vídeo corre.
    if (value.isPlaying != _wasPlaying) {
      _wasPlaying = value.isPlaying;
      unawaited(_setKeepOn(_wasPlaying));
    }
    if (_ended) return;
    final done =
        value.isInitialized &&
        value.duration > Duration.zero &&
        value.position >= value.duration - const Duration(milliseconds: 300) &&
        !value.isPlaying;
    if (done) {
      _ended = true;
      if (hasNext) {
        unawaited(next());
      } else {
        notifyListeners();
      }
    }
  }

  Future<void> _setKeepOn(bool on) async {
    if (_keepOn == on) return;
    _keepOn = on;
    try {
      await _screen.invokeMethod<void>('keepOn', on);
    } on Object {
      // Sin el canal (pruebas) la pantalla se apaga como siempre.
    }
  }

  /// Cierra el vídeo (la X de la barra): libera el reproductor.
  Future<void> close() async {
    _generation++;
    final controller = video;
    controller?.removeListener(_tick);
    video = null;
    videos = const [];
    index = 0;
    error = null;
    loading = false;
    _ended = false;
    _wasPlaying = false;
    _wantPlaying = false;
    unawaited(_interruptions?.cancel());
    _interruptions = null;
    _listeningInterruptions = false;
    _watchMusic(null);
    notifyListeners();
    unawaited(controller?.dispose());
    await _setKeepOn(false);
  }
}
