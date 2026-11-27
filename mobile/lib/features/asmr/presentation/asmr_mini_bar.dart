import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../playback/application/playback_providers.dart';
import '../../ytm/data/liked_tracks.dart';
import '../data/asmr_playback.dart';
import 'asmr_thumbnail.dart';

/// La barra rectangular de abajo con el vídeo de ASMR minimizado. Se ve como el
/// mini reproductor de música (tarjeta con el corazón, el botón de pausa
/// redondo y «siguiente»), con la imagen del vídeo en marcha a la izquierda.
/// Tocarla (o deslizarla hacia arriba) abre la pantalla grande; deslizarla a
/// los lados cambia de vídeo, como en la de música. Va sobre el mini reproductor, en las pestañas
/// y en las páginas, para navegar entre apartados con el vídeo sonando.
class AsmrMiniBar extends ConsumerWidget {
  const AsmrMiniBar({super.key});

  /// Alto de la imagen del vídeo (16:9), como la portada del mini reproductor.
  static const _previewHeight = 42.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Los Me gusta de la cuenta, los mismos del mini reproductor de música.
    LikedTracks? likes;
    try {
      likes = ref.watch(likedTracksProvider);
    } on Object {
      likes = null;
    }
    final playback = AsmrPlayback.instance;
    return ListenableBuilder(
      listenable: playback,
      builder: (context, _) {
        final current = playback.current;
        // Con la pantalla grande abierta, la barra sobra.
        if (current == null || playback.expanded) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context), colors = theme.colorScheme;
        final video = playback.video;
        final failed = playback.error != null;
        void open() => unawaited(context.push('/asmr/watch'));
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: GestureDetector(
            // Como el mini reproductor de música: hacia arriba abre la pantalla
            // grande; a los lados cambia de vídeo. Hacia abajo no hace nada (antes
            // cerraba el vídeo sin querer): se cierra con la X de la pantalla grande.
            onVerticalDragEnd: (details) {
              if ((details.primaryVelocity ?? 0) < -250) open();
            },
            onHorizontalDragEnd: (details) {
              final speed = details.primaryVelocity ?? 0;
              if (speed < -350 && playback.hasNext) {
                unawaited(playback.next());
              } else if (speed > 350 && playback.hasPrevious) {
                unawaited(playback.previous());
              }
            },
            child: Material(
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              color: colors.surfaceContainerHigh,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: open,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                            child: Row(
                              children: [
                                _Preview(
                                  playback: playback,
                                  height: _previewHeight,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      // Letra más pequeña que la de una canción:
                                      // los títulos de los vídeos son largos.
                                      Text(
                                        failed
                                            ? 'No se pudo reproducir'
                                            : current.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              fontSize: 11.5,
                                              height: 1.15,
                                              fontWeight: FontWeight.w600,
                                              color: colors.onSurface,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // El corazón del vídeo que suena (un Me gusta de la
                      // cuenta, como el de las canciones).
                      if (likes != null)
                        ListenableBuilder(
                          listenable: likes,
                          builder: (context, _) {
                            final liked = likes!.isLiked(current.id);
                            return IconButton(
                              tooltip: liked ? 'Quitar Me gusta' : 'Me gusta',
                              iconSize: 22,
                              color: liked ? colors.primary : colors.onSurface,
                              icon: Icon(
                                liked
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                              ),
                              onPressed: () =>
                                  unawaited(likes!.toggle(current.id)),
                            );
                          },
                        ),
                      _PlayButton(playback: playback, video: video),
                      IconButton(
                        tooltip: 'Siguiente vídeo',
                        onPressed: playback.hasNext
                            ? () => unawaited(playback.next())
                            : null,
                        icon: const Icon(Icons.skip_next_rounded),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                  // Avance del vídeo en el borde inferior de la tarjeta.
                  _Progress(video: video),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// El botón redondo de pausa, igual que el del mini reproductor de música.
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.playback, required this.video});

  final AsmrPlayback playback;
  final VideoPlayerController? video;

  @override
  Widget build(BuildContext context) {
    final controller = video;
    final style = IconButton.styleFrom(
      minimumSize: const Size.square(38),
      maximumSize: const Size.square(38),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    // Cargando (o con error) no hay vídeo que pausar.
    if (controller == null) {
      return IconButton.filled(
        style: style,
        iconSize: 22,
        tooltip: playback.error != null ? 'Reintentar' : 'Cargando',
        onPressed: playback.error != null
            ? () => unawaited(playback.retry())
            : null,
        icon: playback.error != null
            ? const Icon(Icons.refresh_rounded)
            : const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
      );
    }
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) => IconButton.filled(
        tooltip: value.isPlaying ? 'Pausar vídeo' : 'Continuar vídeo',
        style: style,
        iconSize: 22,
        onPressed: playback.togglePlay,
        icon: Icon(
          value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
        ),
      ),
    );
  }
}

/// La imagen en marcha del vídeo (o su miniatura mientras carga).
class _Preview extends StatelessWidget {
  const _Preview({required this.playback, required this.height});

  final AsmrPlayback playback;
  final double height;

  @override
  Widget build(BuildContext context) {
    final width = height * 16 / 9;
    final current = playback.current!;
    final video = playback.video;
    if (video != null && video.value.isInitialized) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: width,
          height: height,
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: video.value.size.width,
              height: video.value.size.height,
              child: VideoPlayer(video),
            ),
          ),
        ),
      );
    }
    return AsmrThumbnail(video: current, width: width, radius: 6);
  }
}

/// La línea fina de avance, pegada al borde de abajo.
class _Progress extends StatelessWidget {
  const _Progress({required this.video});

  final VideoPlayerController? video;

  @override
  Widget build(BuildContext context) {
    final controller = video;
    final colors = Theme.of(context).colorScheme;
    if (controller == null) return const SizedBox(height: 2);
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final total = value.duration.inMilliseconds;
        return LinearProgressIndicator(
          minHeight: 2,
          backgroundColor: colors.onSurface.withValues(alpha: .12),
          value: total <= 0
              ? 0
              : (value.position.inMilliseconds / total).clamp(0.0, 1.0),
        );
      },
    );
  }
}
