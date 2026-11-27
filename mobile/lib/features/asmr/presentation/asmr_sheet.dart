import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../connected_library/presentation/track_sheet.dart'
    show shareMusicLink;
import '../data/asmr_client.dart';
import '../data/asmr_downloads.dart';
import 'asmr_thumbnail.dart';

/// El menú de acciones de un vídeo (mantener pulsado el bloque, como en las
/// canciones): reproducir, ir a la página del canal, compartir y abrirlo en
/// YouTube. [channelName] es el nombre del canal; con [onChannelPage] no se
/// ofrece ir a donde ya se está.
Future<void> showAsmrVideoSheet(
  BuildContext context, {
  required AsmrVideo video,
  required String channelName,
  required VoidCallback onPlay,
  bool onChannelPage = false,
}) {
  unawaited(HapticFeedback.mediumImpact());
  unawaited(AsmrDownloads.instance.load());
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.maybeOf(context);
  final link = Uri.https('www.youtube.com', '/watch', {'v': video.id});
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) {
      final theme = Theme.of(sheet), colors = theme.colorScheme;
      void close(VoidCallback action) {
        Navigator.pop(sheet);
        action();
      }

      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  AsmrThumbnail(video: video, width: 112, radius: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            channelName,
                            video.meta,
                          ].where((part) => part.isNotEmpty).join(' • '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.play_arrow_rounded),
              title: const Text('Reproducir vídeo'),
              onTap: () => close(onPlay),
            ),
            if (!onChannelPage && router != null)
              ListTile(
                leading: const Icon(Icons.person_rounded),
                title: Text('Ir a $channelName'),
                onTap: () => close(() => unawaited(router.push('/asmr'))),
              ),
            // Descargar el vídeo (sin límite de duración): suena y se ve sin
            // internet. El estado se actualiza solo mientras baja.
            ListenableBuilder(
              listenable: AsmrDownloads.instance,
              builder: (context, _) {
                final downloads = AsmrDownloads.instance;
                final running = downloads.stateOf(video.id);
                if (downloads.isSaved(video.id)) {
                  return ListTile(
                    leading: const Icon(Icons.download_done_rounded),
                    title: const Text('Descargado'),
                    subtitle: const Text('Toca para quitar la descarga'),
                    onTap: () {
                      Navigator.pop(sheet);
                      unawaited(downloads.remove(video.id));
                      messenger.showSnackBar(
                        const SnackBar(content: Text('Descarga quitada')),
                      );
                    },
                  );
                }
                if (running != null) {
                  final fraction = running.fraction;
                  return ListTile(
                    leading: SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        value: fraction,
                      ),
                    ),
                    title: Text(
                      fraction == null
                          ? 'Preparando la descarga…'
                          : 'Descargando… ${(fraction * 100).round()} %',
                    ),
                    subtitle: const Text('Toca para cancelar'),
                    onTap: () => unawaited(downloads.cancel(video.id)),
                  );
                }
                return ListTile(
                  leading: const Icon(Icons.download_rounded),
                  title: const Text('Descargar vídeo'),
                  onTap: () {
                    Navigator.pop(sheet);
                    messenger.showSnackBar(
                      SnackBar(content: Text('Descargando «${video.title}»')),
                    );
                    unawaited(
                      downloads
                          .download(video, channelName: channelName)
                          .then((saved) {
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  saved
                                      ? 'Descargado «${video.title}»'
                                      : 'No se pudo descargar el vídeo',
                                ),
                              ),
                            );
                          })
                          .catchError((Object _) {
                            messenger.showSnackBar(
                              const SnackBar(
                                content: Text('No se pudo descargar el vídeo'),
                              ),
                            );
                          }),
                    );
                  },
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_rounded),
              title: const Text('Compartir'),
              onTap: () => close(
                () => unawaited(shareMusicLink(messenger, video.title, link)),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('Abrir en YouTube'),
              onTap: () => close(
                () => unawaited(
                  launchUrl(link, mode: LaunchMode.externalApplication).then((
                    opened,
                  ) {
                    if (!opened) {
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text('No se pudo abrir YouTube.'),
                        ),
                      );
                    }
                  }),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
