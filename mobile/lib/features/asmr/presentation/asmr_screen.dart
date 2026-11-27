import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/images/disk_cached_image.dart';
import '../../connected_library/presentation/catalog_pages.dart'
    show FloatingBack, StatusScrim;
import '../data/asmr_client.dart';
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
              final channel = snapshot.data;
              final top = MediaQuery.paddingOf(context).top;
              final bottom = MediaQuery.paddingOf(context).bottom;
              if (channel == null) {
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
                      : const CircularProgressIndicator(),
                );
              }
              final videos = channel.videos;
              final width = MediaQuery.sizeOf(context).width;
              final thumb = (width * .4).clamp(130.0, 200.0);
              return RefreshIndicator(
                onRefresh: _reload,
                edgeOffset: top,
                child: ListView.builder(
                  padding: EdgeInsets.only(bottom: 24 + bottom),
                  itemCount: videos.length + 1,
                  itemBuilder: (context, row) {
                    if (row == 0) {
                      return _Header(
                        channel: channel,
                        top: top,
                        onPlay: () => openAsmrVideo(context, videos, 0),
                        onShuffle: () {
                          final mixed = [...videos]..shuffle();
                          openAsmrVideo(context, mixed, 0);
                        },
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
                          onPlay: () => openAsmrVideo(context, videos, row - 1),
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
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    video.title,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (video.date != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      video.date!,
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
          ),
          const StatusScrim(),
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

class _Header extends StatelessWidget {
  const _Header({
    required this.channel,
    required this.top,
    required this.onPlay,
    required this.onShuffle,
  });

  final AsmrChannel channel;
  final double top;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final avatar = channel.avatar;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, top + 64, 16, 12),
      child: Column(
        children: [
          ClipOval(
            child: SizedBox.square(
              dimension: 132,
              child: avatar == null
                  ? ColoredBox(
                      color: colors.surfaceContainerHigh,
                      child: Icon(
                        Icons.spa_rounded,
                        size: 56,
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  : Image(
                      image: ResizeImage.resizeIfNeeded(
                        396,
                        null,
                        DiskCachedImage(avatar),
                      ),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          ColoredBox(color: colors.surfaceContainerHigh),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            channel.name,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontSize: 28,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Artista • ${AsmrShelf.title}',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${channel.videos.length} vídeos',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: channel.videos.isEmpty ? null : onPlay,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Reproducir'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: channel.videos.isEmpty ? null : onShuffle,
                icon: const Icon(Icons.shuffle_rounded),
                label: const Text('Aleatorio'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
