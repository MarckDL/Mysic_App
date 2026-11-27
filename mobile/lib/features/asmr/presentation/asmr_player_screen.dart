import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../playback/application/playback_providers.dart';
import '../data/asmr_client.dart';
import 'asmr_shelf.dart' show AsmrWatch;
import 'asmr_thumbnail.dart';

/// Reproduce un vídeo (mp4) del canal de ASMR dentro de la app. Al terminar
/// pasa al siguiente de la lista. Pausa la música mientras suena y mantiene la
/// pantalla encendida.
class AsmrPlayerScreen extends ConsumerStatefulWidget {
  const AsmrPlayerScreen({super.key, required this.watch});

  final AsmrWatch watch;

  @override
  ConsumerState<AsmrPlayerScreen> createState() => _AsmrPlayerScreenState();
}

class _AsmrPlayerScreenState extends ConsumerState<AsmrPlayerScreen> {
  static const _screen = MethodChannel('com.mysic/screen');

  VideoPlayerController? _video;
  late int _index = widget.watch.index;
  Object? _error;
  bool _loading = true;
  bool _controls = true;
  bool _ended = false;
  Timer? _hide;

  // Cada apertura de un vídeo tiene su número: si el usuario cambia de vídeo
  // mientras uno carga, el que llega tarde se descarta.
  int _generation = 0;

  List<AsmrVideo> get _videos => widget.watch.videos;
  AsmrVideo get _current => _videos[_index];

  @override
  void initState() {
    super.initState();
    unawaited(ref.read(trackPlaybackControllerProvider).pause());
    unawaited(_keepScreenOn(true));
    unawaited(_open(_index));
  }

  Future<void> _keepScreenOn(bool on) async {
    try {
      await _screen.invokeMethod<void>('keepOn', on);
    } on Object {
      // Sin el canal (pruebas) la pantalla se apaga como siempre.
    }
  }

  Future<void> _open(int index) async {
    final generation = ++_generation;
    final previous = _video;
    previous?.removeListener(_tick);
    setState(() {
      _index = index;
      _video = null;
      _error = null;
      _loading = true;
      _ended = false;
    });
    unawaited(previous?.dispose());
    VideoPlayerController? controller;
    try {
      final stream = await AsmrClient.instance.stream(_videos[index].id);
      if (!mounted || generation != _generation) return;
      controller = VideoPlayerController.networkUrl(
        stream.url,
        formatHint: stream.dash ? VideoFormat.dash : null,
        httpHeaders: {
          if (stream.userAgent.isNotEmpty) 'User-Agent': stream.userAgent,
        },
        videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
      );
      await controller.initialize();
      if (!mounted || generation != _generation) {
        unawaited(controller.dispose());
        return;
      }
      controller.addListener(_tick);
      setState(() {
        _video = controller;
        _loading = false;
      });
      unawaited(controller.play());
      _scheduleHide();
    } on Object catch (error) {
      if (controller != null) unawaited(controller.dispose());
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _tick() {
    final value = _video?.value;
    if (value == null || _ended) return;
    final done =
        value.isInitialized &&
        value.duration > Duration.zero &&
        value.position >= value.duration - const Duration(milliseconds: 300) &&
        !value.isPlaying;
    if (done) {
      _ended = true;
      if (_index + 1 < _videos.length) {
        unawaited(_open(_index + 1));
      } else if (mounted) {
        setState(() => _controls = true);
      }
    }
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && (_video?.value.isPlaying ?? false)) {
        setState(() => _controls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  void _togglePlay() {
    final video = _video;
    if (video == null) return;
    if (video.value.isPlaying) {
      unawaited(video.pause());
      _hide?.cancel();
    } else {
      if (_ended) {
        _ended = false;
        unawaited(video.seekTo(Duration.zero));
      }
      unawaited(video.play());
      _scheduleHide();
    }
    setState(() {});
  }

  Future<void> _toggleFullscreen() async {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    if (landscape) {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  @override
  void dispose() {
    _generation++;
    _hide?.cancel();
    _video?.removeListener(_tick);
    unawaited(_video?.dispose());
    unawaited(_keepScreenOn(false));
    unawaited(SystemChrome.setPreferredOrientations(const []));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final stage = _Stage(
      video: _video,
      loading: _loading,
      error: _error,
      controlsVisible: _controls || _video == null,
      landscape: landscape,
      title: _current.title,
      hasPrevious: _index > 0,
      hasNext: _index + 1 < _videos.length,
      onTap: _toggleControls,
      onPlay: _togglePlay,
      onPrevious: () => unawaited(_open(_index - 1)),
      onNext: () => unawaited(_open(_index + 1)),
      onFullscreen: () => unawaited(_toggleFullscreen()),
      onRetry: () => unawaited(_open(_index)),
      onSeek: _scheduleHide,
    );
    if (landscape) {
      return Scaffold(backgroundColor: Colors.black, body: stage);
    }
    final theme = Theme.of(context);
    final upcoming = _videos.skip(_index + 1).toList();
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: Column(
        children: [
          ColoredBox(
            color: Colors.black,
            child: SafeArea(bottom: false, child: stage),
          ),
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.only(
                bottom: 16 + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: upcoming.length + 1,
              itemBuilder: (context, row) {
                if (row == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _current.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (_current.date != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              _current.date!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        if (upcoming.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 18),
                            child: Text(
                              'A continuación',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                }
                final video = upcoming[row - 1];
                final at = _index + row;
                return InkWell(
                  key: ValueKey('next:${video.id}'),
                  onTap: () => unawaited(_open(at)),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AsmrThumbnail(video: video, width: 140, radius: 10),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            video.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// La imagen del vídeo con sus controles encima.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.video,
    required this.loading,
    required this.error,
    required this.controlsVisible,
    required this.landscape,
    required this.title,
    required this.hasPrevious,
    required this.hasNext,
    required this.onTap,
    required this.onPlay,
    required this.onPrevious,
    required this.onNext,
    required this.onFullscreen,
    required this.onRetry,
    required this.onSeek,
  });

  final VideoPlayerController? video;
  final bool loading;
  final Object? error;
  final bool controlsVisible;
  final bool landscape;
  final String title;
  final bool hasPrevious;
  final bool hasNext;
  final VoidCallback onTap;
  final VoidCallback onPlay;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onFullscreen;
  final VoidCallback onRetry;
  final VoidCallback onSeek;

  @override
  Widget build(BuildContext context) {
    final video = this.video;
    final Widget picture;
    if (video != null) {
      picture = Center(
        child: AspectRatio(
          aspectRatio: video.value.aspectRatio == 0
              ? 16 / 9
              : video.value.aspectRatio,
          child: VideoPlayer(video),
        ),
      );
    } else if (error != null) {
      picture = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'No se pudo reproducir este vídeo.',
              style: TextStyle(color: Colors.white),
            ),
            TextButton(onPressed: onRetry, child: const Text('Reintentar')),
          ],
        ),
      );
    } else {
      picture = const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    final body = Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        picture,
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: onTap,
          child: const SizedBox.expand(),
        ),
        if (video != null && !loading)
          AnimatedOpacity(
            opacity: controlsVisible ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: IgnorePointer(
              ignoring: !controlsVisible,
              child: _Controls(
                video: video,
                title: title,
                landscape: landscape,
                hasPrevious: hasPrevious,
                hasNext: hasNext,
                onPlay: onPlay,
                onPrevious: onPrevious,
                onNext: onNext,
                onFullscreen: onFullscreen,
                onSeek: onSeek,
              ),
            ),
          )
        else
          Positioned(
            top: 4,
            left: 4,
            child: IconButton(
              tooltip: 'Atrás',
              color: Colors.white,
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
      ],
    );
    return landscape ? body : AspectRatio(aspectRatio: 16 / 9, child: body);
  }
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.video,
    required this.title,
    required this.landscape,
    required this.hasPrevious,
    required this.hasNext,
    required this.onPlay,
    required this.onPrevious,
    required this.onNext,
    required this.onFullscreen,
    required this.onSeek,
  });

  final VideoPlayerController video;
  final String title;
  final bool landscape;
  final bool hasPrevious;
  final bool hasNext;
  final VoidCallback onPlay;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onFullscreen;
  final VoidCallback onSeek;

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.black.withValues(alpha: .55),
          Colors.transparent,
          Colors.black.withValues(alpha: .65),
        ],
        stops: const [0, .5, 1],
      ),
    ),
    child: Stack(
      children: [
        Positioned(
          top: 4,
          left: 4,
          right: 12,
          child: Row(
            children: [
              IconButton(
                tooltip: 'Atrás',
                color: Colors.white,
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              if (landscape)
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Center(
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: video,
            builder: (context, value, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Anterior',
                  iconSize: 36,
                  color: Colors.white,
                  disabledColor: Colors.white30,
                  icon: const Icon(Icons.skip_previous_rounded),
                  onPressed: hasPrevious ? onPrevious : null,
                ),
                const SizedBox(width: 12),
                IconButton.filled(
                  tooltip: value.isPlaying ? 'Pausa' : 'Reproducir',
                  iconSize: 40,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: .9),
                    foregroundColor: Colors.black,
                  ),
                  icon: Icon(
                    value.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                  ),
                  onPressed: onPlay,
                ),
                const SizedBox(width: 12),
                IconButton(
                  tooltip: 'Siguiente',
                  iconSize: 36,
                  color: Colors.white,
                  disabledColor: Colors.white30,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: hasNext ? onNext : null,
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 12,
          right: 4,
          bottom: 0,
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: video,
            builder: (context, value, _) {
              final total = value.duration.inMilliseconds;
              final at = value.position.inMilliseconds.clamp(
                0,
                total <= 0 ? 1 : total,
              );
              return Row(
                children: [
                  Text(
                    _clock(value.position),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                        activeTrackColor: Colors.white,
                        inactiveTrackColor: Colors.white30,
                        thumbColor: Colors.white,
                        overlayShape: SliderComponentShape.noOverlay,
                      ),
                      child: Slider(
                        value: at.toDouble(),
                        max: total <= 0 ? 1 : total.toDouble(),
                        onChanged: total <= 0
                            ? null
                            : (v) => video.seekTo(
                                Duration(milliseconds: v.round()),
                              ),
                        onChangeEnd: (_) => onSeek(),
                      ),
                    ),
                  ),
                  Text(
                    _clock(value.duration),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  IconButton(
                    tooltip: landscape
                        ? 'Salir de pantalla completa'
                        : 'Pantalla completa',
                    color: Colors.white,
                    icon: Icon(
                      landscape
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                    ),
                    onPressed: onFullscreen,
                  ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
}
