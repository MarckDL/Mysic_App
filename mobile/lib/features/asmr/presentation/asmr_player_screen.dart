import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../data/asmr_client.dart';
import '../data/asmr_playback.dart';
import 'asmr_sheet.dart';
import 'asmr_thumbnail.dart';

/// La pantalla grande del vídeo de ASMR. El vídeo en sí vive en
/// [AsmrPlayback]: esta pantalla solo lo muestra. Arrastrar hacia abajo (o la
/// flecha de arriba, o «atrás») la minimiza a la barra de abajo y el vídeo
/// sigue sonando mientras se navega por el resto de la app.
class AsmrPlayerScreen extends StatefulWidget {
  const AsmrPlayerScreen({super.key});

  @override
  State<AsmrPlayerScreen> createState() => _AsmrPlayerScreenState();
}

class _AsmrPlayerScreenState extends State<AsmrPlayerScreen>
    with SingleTickerProviderStateMixin {
  final _playback = AsmrPlayback.instance;
  bool _controls = true;
  Timer? _hide;
  VideoPlayerController? _seen;

  // Arrastre hacia abajo: cuánto se ha bajado la pantalla.
  double _drag = 0;
  double _dragFrom = 0;
  late final AnimationController _snap =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 200),
      )..addListener(() {
        setState(
          () => _drag = _dragFrom * (1 - Curves.easeOut.transform(_snap.value)),
        );
      });

  /// Lo que hay que bajar la pantalla (o la velocidad) para minimizarla.
  static const _minimizeDistance = 140.0;
  static const _minimizeVelocity = 800.0;

  @override
  void initState() {
    super.initState();
    _playback.addListener(_changed);
    // Se avisa al acabar el fotograma: avisar en plena construcción de otros
    // widgets (la barra de abajo) no es válido.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _playback.setExpanded(true);
    });
  }

  void _changed() {
    if (!mounted) return;
    // Un vídeo nuevo listo: los controles se esconden a los 3 s.
    if (_playback.video != null && !identical(_playback.video, _seen)) {
      _seen = _playback.video;
      _controls = true;
      _scheduleHide();
    }
  }

  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && _playback.playing) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _scheduleHide();
  }

  void _togglePlay() {
    _playback.togglePlay();
    if (_playback.playing) {
      _hide?.cancel();
    } else {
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

  void _minimize() => unawaited(Navigator.of(context).maybePop());

  /// Cierra el vídeo del todo (no queda la barra de abajo).
  void _close() {
    unawaited(_playback.close());
    unawaited(Navigator.of(context).maybePop());
  }

  void _dragUpdate(DragUpdateDetails details) {
    if (_snap.isAnimating) _snap.stop();
    setState(() => _drag = (_drag + details.delta.dy).clamp(0.0, 700.0));
  }

  void _dragEnd(DragEndDetails details) {
    if (_drag > _minimizeDistance ||
        (details.primaryVelocity ?? 0) > _minimizeVelocity) {
      _minimize();
      return;
    }
    // No llegó: vuelve a su sitio.
    _dragFrom = _drag;
    unawaited(_snap.forward(from: 0));
  }

  @override
  void dispose() {
    _playback.removeListener(_changed);
    _hide?.cancel();
    _snap.dispose();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _playback.setExpanded(false),
    );
    unawaited(SystemChrome.setPreferredOrientations(const []));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _playback,
    builder: (context, _) {
      final current = _playback.current;
      // Se cerró desde la barra mientras esta pantalla estaba abierta.
      if (current == null) return const Scaffold(backgroundColor: Colors.black);
      final landscape =
          MediaQuery.orientationOf(context) == Orientation.landscape;
      Widget stage = _Stage(
        video: _playback.video,
        loading: _playback.loading,
        error: _playback.error,
        controlsVisible: _controls || _playback.video == null,
        landscape: landscape,
        title: current.title,
        hasPrevious: _playback.hasPrevious,
        hasNext: _playback.hasNext,
        onTap: _toggleControls,
        onPlay: _togglePlay,
        onPrevious: () => unawaited(_playback.previous()),
        onNext: () => unawaited(_playback.next()),
        onFullscreen: () => unawaited(_toggleFullscreen()),
        onRetry: () => unawaited(_playback.retry()),
        onSeek: _scheduleHide,
        onMinimize: _minimize,
        onClose: _close,
      );
      if (landscape) {
        return Scaffold(backgroundColor: Colors.black, body: stage);
      }
      // En vertical, arrastrar el vídeo hacia abajo lo minimiza.
      stage = GestureDetector(
        onVerticalDragUpdate: _dragUpdate,
        onVerticalDragEnd: _dragEnd,
        onVerticalDragCancel: () {
          _dragFrom = _drag;
          unawaited(_snap.forward(from: 0));
        },
        child: stage,
      );
      final theme = Theme.of(context);
      final upcoming = _playback.videos.skip(_playback.index + 1).toList();
      // Mientras se baja, la pantalla se achica un poco y se aclara: se nota
      // que se va a convertir en la barra.
      final progress = (_drag / 400).clamp(0.0, 1.0);
      return ColoredBox(
        color: Colors.black.withValues(alpha: 1 - progress),
        child: Transform.translate(
          offset: Offset(0, _drag),
          child: Opacity(
            opacity: 1 - progress * .35,
            child: Scaffold(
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
                                  current.title,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                // Vistas exactas, fecha y Me gusta (la cola solo
                                // trae vistas abreviadas y fecha relativa).
                                _Details(video: current),
                                if (upcoming.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 18),
                                    child: Text(
                                      'A continuación',
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        }
                        final video = upcoming[row - 1];
                        final at = _playback.index + row;
                        return InkWell(
                          key: ValueKey('next:${video.id}'),
                          onTap: () => unawaited(_playback.jump(at)),
                          // Mantener pulsado un vídeo de la cola: el mismo menú de
                          // acciones que en el Inicio y en la página del canal.
                          onLongPress: () => unawaited(
                            showAsmrVideoSheet(
                              context,
                              video: video,
                              channelName:
                                  AsmrClient.instance.state.value?.name ??
                                  'Kaori Ino',
                              onPlay: () => unawaited(_playback.jump(at)),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AsmrThumbnail(
                                  video: video,
                                  width: 140,
                                  radius: 10,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        video.title,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      // Antes desaparecían las vistas y la
                                      // fecha de subida al entrar en la cola.
                                      if (video.meta.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 3,
                                          ),
                                          child: Text(
                                            video.meta,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: theme
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                    ],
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
            ),
          ),
        ),
      );
    },
  );
}

/// Vistas, fecha y Me gusta del vídeo que suena. Muestra enseguida lo que ya
/// se sabe (la fecha y las vistas de la lista) y lo mejora cuando llegan los
/// datos exactos; sin internet se queda con lo de la lista.
class _Details extends StatelessWidget {
  const _Details({required this.video});

  final AsmrVideo video;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return FutureBuilder<AsmrDetails?>(
      // Un vídeo nuevo, otra consulta.
      key: ValueKey('details:${video.id}'),
      future: AsmrClient.instance.details(video.id),
      builder: (context, snapshot) {
        final details = snapshot.data;
        final meta = (details?.meta.isNotEmpty ?? false)
            ? details!.meta
            : video.meta;
        final likes = details?.likes;
        if (meta.isEmpty && likes == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 14,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (meta.isNotEmpty) Text(meta, style: muted),
              if (likes != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.thumb_up_alt_outlined,
                      size: 14,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(likes, style: muted),
                  ],
                ),
            ],
          ),
        );
      },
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
    required this.onMinimize,
    required this.onClose,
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
  final VoidCallback onMinimize;
  final VoidCallback onClose;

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
                onMinimize: onMinimize,
                onClose: onClose,
              ),
            ),
          )
        else
          Positioned(
            top: 4,
            left: 4,
            child: IconButton(
              tooltip: 'Minimizar',
              color: Colors.white,
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
              onPressed: onMinimize,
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
    required this.onMinimize,
    required this.onClose,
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
  final VoidCallback onMinimize;
  final VoidCallback onClose;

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
                tooltip: 'Minimizar',
                color: Colors.white,
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
                onPressed: onMinimize,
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
                )
              else
                const Spacer(),
              IconButton(
                tooltip: 'Cerrar vídeo',
                color: Colors.white,
                icon: const Icon(Icons.close_rounded),
                onPressed: onClose,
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
