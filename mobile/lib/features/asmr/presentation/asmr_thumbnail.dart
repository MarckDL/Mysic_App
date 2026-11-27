import 'package:flutter/material.dart';

import '../../../core/images/disk_cached_image.dart';
import '../data/asmr_client.dart';

/// La miniatura 16:9 de un vídeo, con su duración en la esquina.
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
    final url = video.thumbnail;
    final pixels = (width * MediaQuery.devicePixelRatioOf(context)).round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: colors.surfaceContainerHigh),
            if (url != null)
              Image(
                image: ResizeImage.resizeIfNeeded(
                  pixels,
                  null,
                  DiskCachedImage(url),
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => Icon(
                  Icons.play_circle_outline_rounded,
                  size: height / 2,
                  color: colors.onSurfaceVariant.withValues(alpha: .6),
                ),
              ),
            if (video.durationSeconds != null)
              Positioned(
                right: 6,
                bottom: 6,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .72),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    child: Text(
                      asmrDuration(video.durationSeconds),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
