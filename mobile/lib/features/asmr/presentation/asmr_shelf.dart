import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/offline_mode.dart';
import '../../playback/application/playback_providers.dart';
import '../../playback/application/track_playback_controller.dart';
import '../data/asmr_client.dart';
import '../data/asmr_downloads.dart';
import '../data/asmr_playback.dart';
import '../../search/presentation/music_tiles.dart' show Reveal, Skeleton;
import 'asmr_sheet.dart';
import 'asmr_thumbnail.dart';

/// El bloque «ASMR» del Inicio, bajo Radio: una cadena horizontal con los
/// vídeos del canal y «Ver todo», que abre su propia página como la de un
/// artista. Tocar un vídeo lo reproduce en la app.
class AsmrShelf extends StatefulWidget {
  const AsmrShelf({super.key});

  /// El título del bloque.
  static const title = 'ASMR (Auspiciado por Marck)';

  /// Cuántos vídeos asoman en el Inicio; el resto, en «Ver todo».
  static const shown = 12;

  @override
  State<AsmrShelf> createState() => _AsmrShelfState();
}

class _AsmrShelfState extends State<AsmrShelf> {
  late Future<AsmrChannel> _channel = AsmrClient.instance.channel();

  /// Cuánto se enseña el esqueleto esperando al canal. Pasado esto, si sigue
  /// sin responder, el bloque se retira en vez de latir para siempre.
  static const _patience = Duration(seconds: 10);
  Timer? _giveUp;
  bool _gaveUp = false;

  void _waitForChannel() {
    _giveUp?.cancel();
    _gaveUp = false;
    _giveUp = Timer(_patience, () {
      if (mounted) setState(() => _gaveUp = true);
    });
  }

  @override
  void initState() {
    super.initState();
    _waitForChannel();
    // Para marcar los vídeos ya descargados.
    unawaited(AsmrDownloads.instance.load());
  }

  @override
  void dispose() {
    _giveUp?.cancel();
    super.dispose();
  }

  /// Cuánto de ancho ocupa una tarjeta: caben una y media y la siguiente asoma.
  static double _cardWidth(double maxWidth) =>
      (maxWidth * .62).clamp(180.0, 260.0);

  static double _height(double width) => width * 9 / 16 + 70;

  @override
  Widget build(BuildContext context) => FutureBuilder<AsmrChannel>(
    future: _channel,
    builder: (context, snapshot) {
      final channel = snapshot.data;
      if (channel == null) {
        // Sin conexión o sin respuesta el bloque no estorba; se reintenta al
        // volver a abrir el Inicio.
        if (snapshot.hasError && !OfflineMode.instance.active) {
          return _Retry(
            onTap: () => setState(() {
              _channel = AsmrClient.instance.refresh();
              _waitForChannel();
            }),
          );
        }
        // Mientras llega, el hueco con la forma de las tarjetas: así el bloque
        // no aparece de golpe empujando lo que hay debajo.
        if (snapshot.connectionState != ConnectionState.done &&
            !_gaveUp &&
            !OfflineMode.instance.active) {
          return const _ShelfSkeleton();
        }
        return const SizedBox.shrink();
      }
      if (channel.videos.isEmpty) return const SizedBox.shrink();
      final videos = channel.videos.take(AsmrShelf.shown).toList();
      final theme = Theme.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 18, 0, 8),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      AsmrShelf.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(fontSize: 20),
                    ),
                  ),
                ),
                OutlinedButton(
                  onPressed: () => context.push('/asmr'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: theme.colorScheme.onSurface,
                    side: BorderSide(color: theme.colorScheme.outlineVariant),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: const Text('Ver todo'),
                ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, box) {
              final width = _cardWidth(box.maxWidth);
              return SizedBox(
                height: _height(width),
                // Se desliza de tarjeta en tarjeta, con ajuste, como los
                // demás estantes del Inicio.
                child: _AsmrCarousel(
                  channel: channel,
                  videos: videos,
                  width: width,
                  fraction: (width + 10) / box.maxWidth,
                ),
              );
            },
          ),
        ],
      );
    },
  );
}

/// Las tarjetas del Inicio en un `PageView` con ajuste. Tiene su propio estado
/// para conservar el controlador (y la posición) entre reconstrucciones.
class _AsmrCarousel extends StatefulWidget {
  const _AsmrCarousel({
    required this.channel,
    required this.videos,
    required this.width,
    required this.fraction,
  });

  final AsmrChannel channel;
  final List<AsmrVideo> videos;
  final double width;
  final double fraction;

  @override
  State<_AsmrCarousel> createState() => _AsmrCarouselState();
}

class _AsmrCarouselState extends State<_AsmrCarousel> {
  late PageController _pages = PageController(
    viewportFraction: widget.fraction,
  );

  @override
  void didUpdateWidget(_AsmrCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Al girar la pantalla cambia el ancho de la tarjeta y con él la fracción.
    if ((oldWidget.fraction - widget.fraction).abs() > .001) {
      _pages.dispose();
      _pages = PageController(viewportFraction: widget.fraction);
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel, videos = widget.videos;
    return PageView.builder(
      controller: _pages,
      padEnds: false,
      clipBehavior: Clip.none,
      itemCount: videos.length,
      itemBuilder: (context, i) {
        final card = Padding(
          padding: const EdgeInsets.only(right: 10),
          child: AsmrVideoCard(
            key: ValueKey('asmr:${videos[i].id}'),
            video: videos[i],
            width: widget.width,
            onTap: () => openAsmrVideo(context, channel.videos, i),
            // Mantener pulsado: el menú de acciones del vídeo.
            onLongPress: () => unawaited(
              showAsmrVideoSheet(
                context,
                video: videos[i],
                channelName: channel.name,
                onPlay: () => openAsmrVideo(context, channel.videos, i),
              ),
            ),
          ),
        );
        // Las primeras tarjetas entran una tras otra.
        return i < 3
            ? Reveal(delay: Duration(milliseconds: 90 * i), child: card)
            : card;
      },
    );
  }
}
/// El esqueleto del bloque mientras llegan los vídeos: la cabecera y tres
/// tarjetas con la forma de las reales.
class _ShelfSkeleton extends StatelessWidget {
  const _ShelfSkeleton();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = _AsmrShelfState._cardWidth(box.maxWidth);
      return Skeleton(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 22),
            Skeleton.block(context, width: 190, height: 20, radius: 6),
            const SizedBox(height: 14),
            SizedBox(
              height: _AsmrShelfState._height(width),
              child: ListView(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                clipBehavior: Clip.none,
                children: [
                  for (var i = 0; i < 3; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Skeleton.block(
                            context,
                            width: width,
                            height: width * 9 / 16,
                            radius: 14,
                          ),
                          const SizedBox(height: 10),
                          Skeleton.block(
                            context,
                            width: width * .85,
                            height: 12,
                            radius: 6,
                          ),
                          const SizedBox(height: 7),
                          Skeleton.block(
                            context,
                            width: width * .5,
                            height: 10,
                            radius: 6,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}
/// Abre el reproductor en el vídeo [index] de [videos] (la cadena que sigue).
void openAsmrVideo(BuildContext context, List<AsmrVideo> videos, int index) {
  // Sin internet solo se abren los vídeos descargados.
  if (OfflineMode.instance.active &&
      !AsmrDownloads.instance.isSaved(videos[index].id)) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Los vídeos necesitan internet.')),
    );
    return;
  }
  // El vídeo vive en AsmrPlayback (sobrevive a la pantalla, que puede
  // minimizarse); la música, si sonaba, se pausa.
  TrackPlaybackController? music;
  try {
    music = ProviderScope.containerOf(
      context,
    ).read(trackPlaybackControllerProvider);
  } on Object {
    music = null;
  }
  unawaited(AsmrPlayback.instance.open(videos, index, music: music));
  unawaited(context.push('/asmr/watch'));
}

class AsmrVideoCard extends StatelessWidget {
  const AsmrVideoCard({
    super.key,
    required this.video,
    required this.width,
    required this.onTap,
    this.onLongPress,
  });

  final AsmrVideo video;
  final double width;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: video.title,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AsmrThumbnail(video: video, width: width),
              const SizedBox(height: 6),
              Text(
                video.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
              // Vistas y cuándo se subió.
              if (video.meta.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    video.meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Retry extends StatelessWidget {
  const _Retry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 18, 0, 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            AsmrShelf.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontSize: 20),
          ),
        ),
        TextButton(onPressed: onTap, child: const Text('Reintentar')),
      ],
    ),
  );
}
