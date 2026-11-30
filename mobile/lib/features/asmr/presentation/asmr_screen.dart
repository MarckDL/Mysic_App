import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/images/disk_cached_image.dart';
import '../../connected_library/presentation/catalog_pages.dart'
    show FloatingBack;
import '../data/asmr_client.dart';
import '../data/asmr_downloads.dart';
import '../../connected_library/presentation/home_shelf_cards.dart' show MysicLoader;
import 'asmr_sheet.dart';
import 'asmr_shelf.dart' show AsmrShelf, openAsmrVideo;
import 'asmr_thumbnail.dart';

/// La página del canal de ASMR, como la de un artista: su foto, su nombre y
/// todos sus vídeos (mp4) en una lista. Es el «Ver todo» del Inicio.
class AsmrScreen extends StatefulWidget {
  const AsmrScreen({super.key});

  @override
  State<AsmrScreen> createState() => _AsmrScreenState();
}

class _AsmrScreenState extends State<AsmrScreen> {
  late Future<AsmrChannel> _channel = AsmrClient.instance.channel();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_nearEnd);
    // Para marcar los vídeos ya descargados.
    unawaited(AsmrDownloads.instance.load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // Al acercarse al final se pide la página siguiente (el canal tiene cientos
  // de vídeos: se traen según se necesitan).
  void _nearEnd() {
    // Tras un fallo no se insiste sola (en bucle): hay un botón «Reintentar».
    if (AsmrClient.instance.pageFailed.value) return;
    // Sin dimensiones aún (primer fotograma) no hay nada que medir.
    if (_scroll.hasClients &&
        _scroll.position.hasContentDimensions &&
        _scroll.position.extentAfter < 900) {
      unawaited(AsmrClient.instance.loadMore());
    }
  }

  /// «Reproducir» y «Aleatorio» cuentan con todos los vídeos, no solo con los
  /// ya cargados: primero se piden las páginas que faltan.
  Future<void> _playAll({required bool shuffled}) async {
    final all = await AsmrClient.instance.loadAll();
    if (!mounted || all == null || all.videos.isEmpty) return;
    final videos = shuffled ? ([...all.videos]..shuffle()) : all.videos;
    openAsmrVideo(context, videos, 0);
  }

  Future<void> _reload() async {
    final next = AsmrClient.instance.refresh();
    setState(() => _channel = next);
    try {
      await next;
    } on Object {
      // El error se pinta en la página.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    return Scaffold(
      body: Stack(
        children: [
          FutureBuilder<AsmrChannel>(
            future: _channel,
            builder: (context, snapshot) {
              final first = snapshot.data;
              final top = MediaQuery.paddingOf(context).top;
              final bottom = MediaQuery.paddingOf(context).bottom;
              if (first == null) {
                return Center(
                  child: snapshot.hasError
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('No se pudieron cargar los vídeos.'),
                            const SizedBox(height: 12),
                            TextButton(
                              onPressed: _reload,
                              child: const Text('Reintentar'),
                            ),
                          ],
                        )
                      : const MysicLoader(size: 56),
                );
              }
              final width = MediaQuery.sizeOf(context).width;
              final thumb = (width * .4).clamp(130.0, 200.0);
              return ValueListenableBuilder<AsmrChannel?>(
                valueListenable: AsmrClient.instance.state,
                builder: (context, live, _) {
                  final channel = live ?? first;
                  final videos = channel.videos;
                  // Al llegar una página no hay evento de scroll: se vuelve a
                  // mirar si seguimos cerca del final (o si la lista aún no
                  // llena la pantalla) para pedir la siguiente.
                  if (channel.hasMore) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _nearEnd();
                    });
                  }
                  return RefreshIndicator(
                    onRefresh: _reload,
                    edgeOffset: top,
                    child: ListView.builder(
                      controller: _scroll,
                      padding: EdgeInsets.only(bottom: 24 + bottom),
                      // Una fila más al final mientras faltan páginas.
                      itemCount: videos.length + 1 + (channel.hasMore ? 1 : 0),
                      itemBuilder: (context, row) {
                        if (row == 0) {
                          return _Header(
                            channel: channel,
                            onPlay: () => unawaited(_playAll(shuffled: false)),
                            onShuffle: () =>
                                unawaited(_playAll(shuffled: true)),
                          );
                        }
                        if (row > videos.length) {
                          // Cargando la página siguiente; si falló,
                          // «Reintentar» (antes el indicador giraba para
                          // siempre).
                          return ValueListenableBuilder<bool>(
                            valueListenable: AsmrClient.instance.pageFailed,
                            builder: (context, failed, _) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Center(
                                child: failed
                                    ? TextButton.icon(
                                        onPressed: () => unawaited(
                                          AsmrClient.instance.loadMore(),
                                        ),
                                        icon: const Icon(Icons.refresh_rounded),
                                        label: const Text(
                                          'No se pudieron cargar más. Reintentar',
                                        ),
                                      )
                                    : const SizedBox.square(
                                        dimension: 24,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                        ),
                                      ),
                              ),
                            ),
                          );
                        }
                        final video = videos[row - 1];
                        return InkWell(
                          key: ValueKey('asmr:${video.id}'),
                          onTap: () => openAsmrVideo(context, videos, row - 1),
                          // Mantener pulsado: el menú de acciones del vídeo.
                          onLongPress: () => unawaited(
                            showAsmrVideoSheet(
                              context,
                              video: video,
                              channelName: channel.name,
                              onChannelPage: true,
                              onPlay: () =>
                                  openAsmrVideo(context, videos, row - 1),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AsmrThumbnail(
                                  video: video,
                                  width: thumb,
                                  radius: 12,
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
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      if (video.meta.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          video.meta,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              );
            },
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            left: 12,
            child: const FloatingBack(),
          ),
        ],
      ),
    );
  }
}

/// El encabezado igual que el de los demás artistas: la foto a todo el ancho
/// (cuadrada, sin recorte redondo), fundida con el fondo, y debajo el nombre
/// con los botones de reproducir.
class _Header extends StatelessWidget {
  const _Header({
    required this.channel,
    required this.onPlay,
    required this.onShuffle,
  });

  final AsmrChannel channel;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  /// YouTube sirve el avatar en el tamaño que dice la URL (`=s160-…`): para
  /// llenar el ancho de la pantalla se pide uno grande.
  static String _large(String url) =>
      url.replaceFirst(RegExp(r'=s\d+'), '=s1080');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final paper = colors.surface;
    final avatar = channel.avatar;
    // 1:1 como en las páginas de artista, con tope para pantallas anchas.
    final side = MediaQuery.sizeOf(context).width.clamp(0.0, 520.0).toDouble();
    final count =
        '${channel.videos.length}${channel.hasMore ? '+' : ''} vídeos';
    return SizedBox(
      height: side,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (avatar == null)
            ColoredBox(
              color: colors.surfaceContainerHigh,
              child: Icon(
                Icons.person_outline,
                size: side / 3,
                color: colors.onSurfaceVariant,
              ),
            )
          else
            Image(
              image: ResizeImage.resizeIfNeeded(
                (side * MediaQuery.devicePixelRatioOf(context)).round(),
                null,
                DiskCachedImage(_large(avatar)),
              ),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  ColoredBox(color: colors.surfaceContainerHigh),
            ),
          // Velo que funde la foto con el fondo en el 70 % inferior (el mismo
          // de las demás páginas de artista).
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, .3, .55, .78, 1],
                colors: [
                  paper.withValues(alpha: .25),
                  paper.withValues(alpha: 0),
                  paper.withValues(alpha: .32),
                  paper.withValues(alpha: .82),
                  paper,
                ],
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 12,
            bottom: 8,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'ARTISTA',
                        style: theme.textTheme.labelSmall?.copyWith(
                          letterSpacing: 1,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        channel.name,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontSize: 28,
                          height: 1.14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '${AsmrShelf.title} • $count',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Los mismos botones redondos que las demás páginas de artista.
                IconButton.outlined(
                  tooltip: 'Aleatorio',
                  onPressed: channel.videos.isEmpty ? null : onShuffle,
                  icon: const Icon(Icons.shuffle_rounded),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  tooltip: 'Reproducir',
                  iconSize: 30,
                  onPressed: channel.videos.isEmpty ? null : onPlay,
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
