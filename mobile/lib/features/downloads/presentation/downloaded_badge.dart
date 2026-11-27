import 'package:flutter/material.dart';

import '../data/download_store.dart';

/// La insignia de «canción descargada»: el mismo icono que llevan los vídeos
/// de ASMR descargados (una pastilla oscura con la marca de descargado). Se
/// pone en todos los bloques de canciones: fila suelta, álbum, playlist,
/// cola, resultados… Solo se ve si la canción está guardada en el teléfono, y
/// aparece o desaparece sola al descargar o quitar la descarga.
class DownloadedBadge extends StatelessWidget {
  const DownloadedBadge({
    super.key,
    required this.videoId,
    this.size = 13,
    this.startPadding = 0,
  });

  /// El identificador de YouTube de la canción; sin él no hay insignia.
  final String? videoId;
  final double size;

  /// Espacio a la izquierda, que solo se ocupa cuando la insignia se ve.
  final double startPadding;

  /// ¿Está guardada [videoId] en el teléfono?
  static bool isSaved(String? videoId) =>
      videoId != null &&
      videoId.isNotEmpty &&
      DownloadStore.instance.infoOf(videoId) != null;

  /// La insignia pegada a la esquina de arriba a la izquierda de una portada:
  /// para usar como hijo de un `Stack`.
  static Widget corner(String? videoId, {double inset = 3, double size = 13}) =>
      videoId == null
      ? const SizedBox.shrink()
      : ListenableBuilder(
          listenable: DownloadStore.instance,
          builder: (context, _) => isSaved(videoId)
              ? Positioned(
                  left: inset,
                  top: inset,
                  child: _Pill(size: size),
                )
              : const SizedBox.shrink(),
        );

  @override
  Widget build(BuildContext context) {
    final id = videoId;
    if (id == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: DownloadStore.instance,
      builder: (context, _) => isSaved(id)
          ? Padding(
              padding: EdgeInsets.only(left: startPadding),
              child: _Pill(size: size),
            )
          : const SizedBox.shrink(),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Descargada',
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2.5),
        child: Icon(
          Icons.download_done_rounded,
          size: size,
          color: Colors.white,
        ),
      ),
    ),
  );
}
