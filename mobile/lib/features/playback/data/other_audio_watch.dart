import 'dart:async';

import 'package:flutter/services.dart';

/// ¿Está sonando algo de otra app? (`AudioManager.isMusicActive`).
Future<bool> otherAudioActive() async {
  try {
    const channel = MethodChannel('com.mysic/audio_focus');
    return await channel.invokeMethod<bool>('otherAudioActive') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Espera a que otra app que se quedó con el audio «para siempre» deje de
/// sonar (un estado de WhatsApp, un vídeo) para devolver la música.
///
/// Android avisa de la pérdida permanente del foco, pero no de cuándo se
/// libera: sin esto la música se quedaba parada tras ver un estado. Solo
/// reanuda si la otra app llegó a sonar y luego calló; si nunca sonó, la
/// persona abrió otra cosa y no se toca nada.
class OtherAudioWatch {
  OtherAudioWatch({
    this.isActive = otherAudioActive,
    this.poll = const Duration(milliseconds: 800),
    this.startWindow = const Duration(seconds: 8),
    this.quietPolls = 2,
    this.limit = const Duration(minutes: 10),
  });

  final Future<bool> Function() isActive;
  final Duration poll, startWindow, limit;
  final int quietPolls;
  Timer? _timer;

  bool get running => _timer != null;

  /// Empieza a vigilar. `stillWanted` dice si sigue haciendo falta reanudar
  /// (la persona pudo tomar el mando) y `onQuiet` reanuda.
  void start({
    required bool Function() stillWanted,
    required void Function() onQuiet,
  }) {
    stop();
    var heard = false, quiet = 0, busy = false, ticks = 0;
    _timer = Timer.periodic(poll, (timer) async {
      if (busy) return;
      busy = true;
      try {
        final elapsed = poll * ++ticks;
        if (!stillWanted() || elapsed > limit) return stop();
        final active = await isActive();
        if (_timer != timer) return;
        if (active) {
          heard = true;
          quiet = 0;
        } else if (!heard) {
          if (elapsed > startWindow) stop();
        } else if (++quiet >= quietPolls) {
          stop();
          if (stillWanted()) onQuiet();
        }
      } finally {
        busy = false;
      }
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
