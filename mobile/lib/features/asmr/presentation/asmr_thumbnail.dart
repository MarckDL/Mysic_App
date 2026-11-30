import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/images/disk_cached_image.dart';
import '../data/asmr_client.dart';
import '../data/asmr_downloads.dart';

/// La miniatura 16:9 de un vídeo, con su duración en la esquina y, si está
/// descargado (o bajándose), su insignia arriba a la izquierda.
class AsmrThumbnail extends StatelessWidget {
  const AsmrThumbnail({
    super.key,
    required this.video,
    required this.width,
    this.radius = 14,
  });

  final AsmrVideo video;
  final double width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final height = width * 9 / 16;
    final pixels = (width * MediaQuery.devicePixelRatioOf(context)).round();
    return ListenableBuilder(
      listenable: AsmrDownloads.instance,
      builder: (context, _) {
        final downloads = AsmrDownloads.instance;
        final saved = downloads.savedVideo(video.id);
        final running = downloads.stateOf(video.id);
        // Descargado: se usa la miniatura guardada (sirve sin internet).
        final file = saved?.thumbnailFile ?? video.thumbnailFile;
        final url = video.thumbnail;
        final Widget? picture = file != null && File(file).existsSync()
            ? Image.file(
                File(file),
                fit: BoxFit.cover,
                cacheWidth: pixels,
                gaplessPlayback: true,
              )
            : url != null
            ? Image(
                image: ResizeImage.resizeIfNeeded(
                  pixels,
                  null,
                  DiskCachedImage(url),
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                // Entra con un fundido en vez de aparecer de golpe.
                frameBuilder: (context, child, frame, synchronous) =>
                    synchronous
                    ? child
                    : AnimatedOpacity(
                        opacity: frame == null ? 0 : 1,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                        child: child,
                      ),
                errorBuilder: (_, _, _) => Icon(
                  Icons.play_circle_outline_rounded,
                  size: height / 2,
                  color: colors.onSurfaceVariant.withValues(alpha: .6),
                ),
              )
            : null;
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: colors.surfaceContainerHigh),
                ?picture,
                // Un degradado abajo para que la duración se lea sobre cualquier
                // miniatura.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: height * .42,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: .45),
                        ],
                      ),
                    ),
                  ),
                ),
                if (video.durationSeconds != null)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: _Badge(
                      child: Text(asmrDuration(video.durationSeconds)),
                    ),
                  ),
                if (saved != null)
                  const Positioned(
                    left: 6,
                    top: 6,
                    child: _Badge(
                      child: Icon(
                        Icons.download_done_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  )
                else if (running != null)
                  Positioned(
                    left: 6,
                    top: 6,
                    child: _Badge(
                      child: SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: running.fraction,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Una pastilla oscura sobre la imagen (duración, descargado…).
class _Badge extends StatelessWidget {
  const _Badge({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: .72),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: DefaultTextStyle.merge(
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
        child: child,
      ),
    ),
  );
}
