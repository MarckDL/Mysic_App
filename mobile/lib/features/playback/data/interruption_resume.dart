import 'package:audio_session/audio_session.dart';

/// Qué hacer con la reproducción cuando otra app pide el audio un momento (un
/// audio de WhatsApp, una llamada, una alarma) y luego lo devuelve.
///
/// Es la misma lógica que trae `just_audio` con `handleInterruptions: true`.
/// Mysic la lleva aparte porque desactiva esa opción para gestionar el foco
/// él mismo; al hacerlo, pausaba al empezar la interrupción y nunca reanudaba
/// al terminar, y la música se quedaba parada tras cada audio.
class InterruptionResume {
  bool _resume = false;

  /// Había música sonando cuando empezó una interrupción y falta reanudarla.
  bool get pending => _resume;

  /// Empieza una interrupción. Devuelve `true` si hay que pausar ahora.
  ///
  /// Solo se anota para reanudar lo que estaba sonando: si ya estaba en pausa
  /// (la pausó la persona), al terminar no se le debe dar a reproducir.
  bool begin(AudioInterruptionType type, {required bool playing}) {
    switch (type) {
      case AudioInterruptionType.duck:
        // Bajar el volumen lo hace el sistema; no hay nada que reanudar.
        _resume = false;
        return false;
      case AudioInterruptionType.pause:
      case AudioInterruptionType.unknown:
        if (!playing) return false;
        _resume = true;
        return true;
    }
  }

  /// Termina la interrupción. Devuelve `true` si hay que reanudar.
  ///
  /// Solo con `pause`: el foco ha vuelto. Con `unknown` otra app se ha quedado
  /// con el audio para siempre (p. ej. abrieron otro reproductor) y reanudar
  /// taparía lo que la persona eligió.
  bool end(AudioInterruptionType type) {
    final resume = type == AudioInterruptionType.pause && _resume;
    _resume = false;
    return resume;
  }

  /// La persona tomó el mando (pausó, reprodujo, cambió de canción): ya no se
  /// reanuda sola.
  void cancel() => _resume = false;
}
