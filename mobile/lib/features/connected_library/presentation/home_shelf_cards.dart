import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../search/data/track_views.dart';
import '../../search/presentation/catalog_widgets.dart';
import '../../search/presentation/music_tiles.dart';
import '../domain/music_mode.dart';

/// Títulos con que YouTube Music llama a sus estantes de canciones en filas
/// («Quick picks», «Song mixes»…), en los idiomas que ya trae Limusic. YouTube
/// no manda un identificador estable del estante: se reconoce por el título.
/// Si YouTube lo reformula, basta con añadir aquí la nueva forma.
const _mixTitles = {
  'quick picks',
  'song mixes',
  'mixes de canciones',
  'selecciones rápidas',
  'selecciones rapidas',
  'schnellauswahl',
  'sélection rapide',
  'selection rapide',
  'pilihan cepat',
  'scelte rapide',
  'おすすめ',
  '빠른 선곡',
  'szybki wybór',
  'escolha a dedo',
  'selecții rapide',
  'рекомендуем',
  'hızlı seçimler',
  'швидкий вибір',
  'chọn nhanh đài phát',
  '猜你喜欢',
  '歌曲快選',
};

/// Los de «De tu biblioteca» («From your library»).
const _libraryTitles = {
  'from your library',
  'de tu biblioteca',
  'aus deiner mediathek',
  'de votre bibliothèque',
  'dari koleksi anda',
  'dalla tua raccolta',
  'ライブラリから',
  '내 보관함에 있는 음악',
  'z twojej biblioteki',
  'da sua biblioteca',
  'din biblioteca ta',
  'из вашей библиотеки',
  'kitaplığınızdan',
  'з вашої бібліотеки',
  'dựa trên thư viện của bạn',
  '来自你的媒体库',
  '你的媒體庫',
  // «De la comunidad» (playlists de otros usuarios) lleva la misma tarjeta.
  'from the community',
  'de la comunidad',
  'aus der community',
  'de la communauté',
  'dalla community',
  'da comunidade',
  'z społeczności',
  'от сообщества',
  'topluluktan',
  'コミュニティから',
  '커뮤니티 제공',
};

/// ¿Es el estante «Mixes de canciones» (filas de canciones que se pasan de
/// lado, con «Reproducir todo»)?
bool isMixShelf(String? title) =>
    title != null && _mixTitles.contains(title.trim().toLowerCase());

/// ¿Es el estante «De tu biblioteca» o «De la comunidad»?
bool isLibraryShelf(String? title) =>
    title != null && _libraryTitles.contains(title.trim().toLowerCase());

/// «Mixes de canciones»: la cabecera con «Reproducir todo» y las filas en
/// columnas de cuatro, como el estante de canciones de Limusic. Sin el menú de
/// tres puntos de cada fila: las opciones se abren al mantener pulsada.
class MixShelfHeader extends StatelessWidget {
  const MixShelfHeader({
    super.key,
    required this.title,
    required this.onPlayAll,
  });

  final String title;
  final VoidCallback? onPlayAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(fontSize: 20),
              ),
            ),
          ),
          if (onPlayAll != null)
            OutlinedButton(
              onPressed: onPlayAll,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: theme.colorScheme.onSurface,
                side: BorderSide(color: theme.colorScheme.outlineVariant),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              child: const Text('Reproducir todo'),
            ),
        ],
      ),
    );
  }
}

/// Las canciones de una playlist o un álbum para la vista previa de su tarjeta.
typedef PlaylistPreview = Future<List<MusicTrack>> Function(MusicItem item);

/// «De tu biblioteca»: tarjetas anchas que se pasan de lado, cada una con la
/// portada y el título de la playlist a la izquierda y sus primeras canciones
/// a la derecha.
class LibraryMixShelf extends StatefulWidget {
  const LibraryMixShelf({
    super.key,
    required this.entries,
    required this.preview,
    required this.onOpen,
    required this.onPlay,
    required this.onTrack,
    required this.onHold,
  });

  /// Playlists y álbumes del estante, en el orden en que los manda YouTube.
  final List<MusicItem> entries;
  final PlaylistPreview preview;
  final void Function(MusicItem item) onOpen;

  /// El botón de reproducir de la tarjeta: toda la playlist desde la primera.
  final void Function(List<MusicTrack> tracks) onPlay;

  /// Una canción de la vista previa: suena esa, con la playlist detrás.
  final void Function(MusicTrack track, List<MusicTrack> tracks) onTrack;
  final void Function(MusicTrack track) onHold;

  @override
  State<LibraryMixShelf> createState() => _LibraryMixShelfState();
}

class _LibraryMixShelfState extends State<LibraryMixShelf> {
  final _pages = PageController(viewportFraction: .92);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: LibraryMixCard.height,
    child: PageView.builder(
      controller: _pages,
      padEnds: false,
      clipBehavior: Clip.none,
      itemCount: widget.entries.length,
      itemBuilder: (context, index) {
        final item = widget.entries[index];
        return Padding(
          padding: const EdgeInsets.only(right: 10),
          child: LibraryMixCard(
            key: ValueKey('library-mix:${item.id}'),
            item: item,
            preview: widget.preview,
            onOpen: () => widget.onOpen(item),
            onPlay: widget.onPlay,
            onTrack: widget.onTrack,
            onHold: widget.onHold,
          ),
        );
      },
    ),
  );
}

class LibraryMixCard extends StatefulWidget {
  const LibraryMixCard({
    super.key,
    required this.item,
    required this.preview,
    required this.onOpen,
    required this.onPlay,
    required this.onTrack,
    required this.onHold,
  });

  /// Alto de la tarjeta: la portada con su título a la izquierda, tres filas
  /// de canción a la derecha.
  static const height = 206.0;
  static const _cover = 112.0;
  static const _rows = 3;

  /// Alto de cada fila de canción. Fijo y alineado arriba: con menos de tres
  /// canciones (una playlist de una sola) no se reparte el hueco entre ellas.
  static const _rowHeight = 58.0;

  /// Una playlist o un álbum: la tarjeta es la misma.
  final MusicItem item;
  final PlaylistPreview preview;
  final VoidCallback onOpen;
  final void Function(List<MusicTrack> tracks) onPlay;
  final void Function(MusicTrack track, List<MusicTrack> tracks) onTrack;
  final void Function(MusicTrack track) onHold;

  @override
  State<LibraryMixCard> createState() => _LibraryMixCardState();
}

class _LibraryMixCardState extends State<LibraryMixCard> {
  // Las canciones se piden al construirse la tarjeta, que solo existe mientras
  // está a la vista (o a punto): no se piden las de todas las playlists.
  late final Future<List<MusicTrack>> _tracks = widget.preview(widget.item);

  bool get _isAlbum => widget.item is MusicAlbum;

  String? get _thumbnail => switch (widget.item) {
    MusicPlaylist(:final thumbnailUrl) => thumbnailUrl,
    MusicAlbum(:final thumbnailUrl) => thumbnailUrl,
    _ => null,
  };

  String get _subtitle {
    final item = widget.item;
    if (item is MusicAlbum) {
      final parts = [
        item.detail,
        item.artist,
      ].whereType<String>().where((part) => part.trim().isNotEmpty);
      return parts.isEmpty ? 'Álbum' : parts.join(' • ');
    }
    if (item is MusicPlaylist) {
      final parts = [if (item.isPrivate) 'Privada', item.countLabel];
      final text = parts.whereType<String>().join(' • ');
      if (text.isNotEmpty) return text;
    }
    return 'Playlist';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final item = widget.item;
    return Material(
      color: colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: LibraryMixCard._cover,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        TrackArtwork(
                          url: _thumbnail,
                          size: LibraryMixCard._cover,
                          borderRadius: 14,
                          fallbackIcon: _isAlbum
                              ? Icons.album
                              : Icons.queue_music,
                        ),
                        Positioned(
                          right: 6,
                          bottom: 6,
                          child: FutureBuilder<List<MusicTrack>>(
                            future: _tracks,
                            builder: (context, snapshot) => _PlayDot(
                              label: _isAlbum
                                  ? 'Reproducir álbum'
                                  : 'Reproducir playlist',
                              onTap:
                                  snapshot.hasData && snapshot.data!.isNotEmpty
                                  ? () => widget.onPlay(snapshot.data!)
                                  : widget.onOpen,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FutureBuilder<List<MusicTrack>>(
                  future: _tracks,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const _PreviewSkeleton();
                    }
                    final tracks = snapshot.data ?? const <MusicTrack>[];
                    if (snapshot.hasError || tracks.isEmpty) {
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _isAlbum
                              ? 'Abre el álbum para ver sus canciones'
                              : 'Abre la playlist para ver sus canciones',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      );
                    }
                    return Column(
                      children: [
                        for (final track in tracks.take(LibraryMixCard._rows))
                          SizedBox(
                            height: LibraryMixCard._rowHeight,
                            child: _PreviewRow(
                              track: track,
                              onTap: () => widget.onTrack(track, tracks),
                              onLongPress: () => widget.onHold(track),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// El botón redondo de reproducir sobre la portada.
class _PlayDot extends StatelessWidget {
  const _PlayDot({required this.onTap, required this.label});

  final VoidCallback onTap;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: colors.inverseSurface.withValues(alpha: .86),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox.square(
            dimension: 34,
            child: Icon(
              Icons.play_arrow_rounded,
              size: 22,
              color: colors.onInverseSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// Una canción de la vista previa: carátula pequeña, título y artista con sus
/// visualizaciones.
class _PreviewRow extends StatelessWidget {
  const _PreviewRow({
    required this.track,
    required this.onTap,
    required this.onLongPress,
  });

  final MusicTrack track;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(10),
      child: Row(
        children: [
          TrackArtwork(url: track.thumbnailUrl, size: 40, borderRadius: 6),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SubtitleWithViews(
                  subtitle: track.artist,
                  videoId: track.id,
                  viewsText: track.viewsText,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewSkeleton extends StatelessWidget {
  const _PreviewSkeleton();

  @override
  Widget build(BuildContext context) => Skeleton(
    child: Column(
      children: [
        for (var i = 0; i < LibraryMixCard._rows; i++)
          SizedBox(
            height: LibraryMixCard._rowHeight,
            child: Row(
              children: [
                Skeleton.block(context, width: 40, height: 40, radius: 6),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Skeleton.block(
                        context,
                        width: 90.0 + (i % 2) * 24,
                        height: 11,
                      ),
                      const SizedBox(height: 7),
                      Skeleton.block(context, width: 60, height: 9),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// El cargador de Mysic, a imitación del de Limusic: un arco que gira y crece
/// y mengua alrededor de una nota que late. Un solo color.
class MysicLoader extends StatefulWidget {
  const MysicLoader({super.key, this.size = 48, this.color});

  final double size;
  final Color? color;

  @override
  State<MysicLoader> createState() => _MysicLoaderState();
}

class _MysicLoaderState extends State<MysicLoader>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Con las animaciones desactivadas queda un arco quieto.
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      unawaited(_controller.repeat());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return Semantics(
      label: 'Cargando',
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;
            // La nota respira: entre el 55 % y el 100 % de opacidad.
            final pulse = .55 + .45 * (0.5 + 0.5 * math.sin(t * 2 * math.pi));
            return Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: Size.square(widget.size),
                  painter: _ArcPainter(progress: t, color: color),
                ),
                Opacity(
                  opacity: pulse,
                  child: Icon(
                    Icons.music_note_rounded,
                    size: widget.size * .46,
                    color: color,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * .075;
    final rect = Offset.zero & size;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    // El arco gira una vuelta por ciclo y su largo va de 60° a 270°.
    final grow = .5 - .5 * math.cos(progress * 2 * math.pi);
    final sweep = (60 + 210 * grow) * math.pi / 180;
    final start = progress * 2 * math.pi * 2 - math.pi / 2;
    canvas.drawArc(rect.deflate(stroke / 2), start, sweep, false, paint);
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.progress != progress || old.color != color;
}

/// El esqueleto del Inicio mientras llega: la forma de lo que va a salir
/// (una cabecera, un carrusel de tarjetas y un estante de cuatro filas), como
/// los marcadores de Limusic, con el cargador de Mysic encima.
class HomeSkeleton extends StatelessWidget {
  const HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final card = math.min(150.0, (box.maxWidth - 48) / 2.3);
      final shapes = Skeleton(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 18),
            Skeleton.block(context, width: 150, height: 20, radius: 6),
            const SizedBox(height: 14),
            SizedBox(
              height: card + 54,
              child: ListView(
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (var i = 0; i < 4; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Skeleton.block(
                            context,
                            width: card,
                            height: card,
                            radius: 16,
                          ),
                          const SizedBox(height: 10),
                          Skeleton.block(
                            context,
                            width: card * .8,
                            height: 12,
                            radius: 6,
                          ),
                          const SizedBox(height: 7),
                          Skeleton.block(
                            context,
                            width: card * .5,
                            height: 10,
                            radius: 6,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Skeleton.block(context, width: 190, height: 20, radius: 6),
            const SizedBox(height: 8),
            for (var i = 0; i < 4; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Skeleton.block(context, width: 48, height: 48, radius: 6),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Skeleton.block(
                            context,
                            width: 150.0 + (i % 3) * 36,
                            height: 12,
                            radius: 6,
                          ),
                          const SizedBox(height: 8),
                          Skeleton.block(
                            context,
                            width: 96,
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
      // El cargador va aparte: no debe latir con el esqueleto.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          shapes,
          const SizedBox(height: 18),
          const Center(child: MysicLoader()),
        ],
      );
    },
  );
}
