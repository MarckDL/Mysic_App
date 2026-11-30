import 'dart:async';

/// Un hueco de descarga concedido por [DownloadScheduler]. Hay que devolverlo
/// con [DownloadScheduler.release] al terminar (con éxito o con error).
class DownloadSlot {
  DownloadSlot._(this.key, this.prefetch);

  /// Lo que se descarga (la URL), para poder promover o descartar la petición.
  final String key;

  /// Precarga (baja prioridad) frente a lo que el usuario está viendo.
  bool prefetch;

  bool _granted = false;
  bool _countedAsPrefetch = false;
  final _ready = Completer<DownloadSlot>();
}

/// La descarga se descartó antes de empezar (era una precarga que ya no hacía
/// falta). No es un fallo: quien la pidió simplemente no la necesita.
class DownloadSuperseded implements Exception {
  const DownloadSuperseded();

  @override
  String toString() => 'DownloadSuperseded';
}

/// Reparte un número limitado de descargas simultáneas.
///
/// El `HttpClient` de dart:io ya limita las conexiones por servidor, pero las
/// atiende en orden de llegada y no se pueden descartar: al saltar de canción
/// varias veces seguidas, las portadas que hacen falta ahora esperaban detrás
/// de las precargas de las canciones que ya se pasaron. Aquí:
///
///  * lo que se está viendo (primer plano) pasa siempre antes que las
///    precargas, y entre dos cosas a la vista va primero la última pedida (es
///    la que el usuario tiene delante);
///  * las precargas salen en el orden en que se pidieron (de la más cercana a
///    la más lejana) y nunca ocupan más de [maxPrefetchActive] huecos, para
///    que siempre quede sitio para lo que se ve;
///  * una precarga en cola se puede descartar ([dropPrefetch]) o promover a
///    primer plano ([promote]) cuando alguien la necesita de verdad.
class DownloadScheduler {
  DownloadScheduler({this.maxActive = 8, this.maxPrefetchActive = 3})
    : assert(maxPrefetchActive <= maxActive);

  final int maxActive;
  final int maxPrefetchActive;

  final _waiting = <DownloadSlot>[];
  int _active = 0;
  int _activePrefetch = 0;

  int get active => _active;
  int get waiting => _waiting.length;

  /// Pide un hueco; se completa cuando toca. Falla con [DownloadSuperseded] si
  /// se descarta una precarga que seguía en cola.
  Future<DownloadSlot> acquire(String key, {required bool prefetch}) {
    final slot = DownloadSlot._(key, prefetch);
    _waiting.add(slot);
    _pump();
    return slot._ready.future;
  }

  /// Devuelve el hueco y deja pasar al siguiente.
  void release(DownloadSlot slot) {
    if (!slot._granted) return;
    slot._granted = false;
    _active--;
    if (slot._countedAsPrefetch) _activePrefetch--;
    _pump();
  }

  /// Alguien necesita ya esta descarga: si era una precarga en cola, pasa a
  /// primer plano. Si ya está en marcha, ahora cuenta como primer plano.
  void promote(String key) {
    var changed = false;
    for (final slot in _waiting) {
      if (slot.key == key && slot.prefetch) {
        slot.prefetch = false;
        changed = true;
      }
    }
    if (changed) _pump();
  }

  /// Descarta las precargas en cola cuya clave no está en [keep] (las
  /// canciones que el usuario ya pasó de largo). Devuelve cuántas.
  int dropPrefetch(Set<String> keep) {
    final dropped = _waiting
        .where((slot) => slot.prefetch && !keep.contains(slot.key))
        .toList();
    for (final slot in dropped) {
      _waiting.remove(slot);
      slot._ready.completeError(const DownloadSuperseded());
    }
    return dropped.length;
  }

  void _pump() {
    while (_active < maxActive) {
      var index = _waiting.lastIndexWhere((slot) => !slot.prefetch);
      if (index < 0 && _activePrefetch < maxPrefetchActive) {
        index = _waiting.indexWhere((slot) => slot.prefetch);
      }
      if (index < 0) return;
      final slot = _waiting.removeAt(index);
      slot
        .._granted = true
        .._countedAsPrefetch = slot.prefetch;
      _active++;
      if (slot.prefetch) _activePrefetch++;
      slot._ready.complete(slot);
    }
  }
}
