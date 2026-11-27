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

  @override
  void initState() {
    super.initState();
    // Para marcar los vídeos ya descargados.
    unawaited(AsmrDownloads.instance.load());
  }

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
            }),
          );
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
            padding: const EdgeInsets.fromLTRB(0, 18, 0, 6),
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
                TextButton(
                  onPressed: () => context.push('/asmr'),
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.onSurface,
                  ),
                  child: const Text('Ver todo'),
                ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, box) {
              // Caben una y media: la siguiente asoma por el borde.
              final width = (box.maxWidth * .62).clamp(180.0, 260.0);
              return SizedBox(
                height: width * 9 / 16 + 70,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  itemCount: videos.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, i) => AsmrVideoCard(
                    key: ValueKey('asmr:${videos[i].id}'),
                    video: videos[i],
                    width: width,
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
                ),
              );
            },
          ),
        ],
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
