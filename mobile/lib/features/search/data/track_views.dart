import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// «1,2 M visualizaciones», como las escribe YouTube en español: hasta 999 sin
/// abreviar, luego «K», «M» y «mil M»; una decimal por debajo de 10 de cada
/// unidad («1,5 K») y ninguna desde ahí («50 K»).
String formatViews(int views) {
  if (views == 1) return '1 visualización';
  if (views < 1000) return '$views visualizaciones';
  String short(double value, String unit) {
    final text = value < 10
        ? value.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')
        : value.round().toString();
    return '${text.replaceAll('.', ',')} $unit visualizaciones';
  }

  // Los límites son los de «redondea a 1000 de la unidad de abajo»: 999 999 es
  // «1 M», no «1000 K».
  if (views < 999500) return short(views / 1000, 'K');
  if (views < 999500000) return short(views / 1000000, 'M');
  return short(views / 1000000000, 'mil M');
}

/// Las visualizaciones de las canciones y vídeos que salen en las listas. Las
/// pide la capa nativa (la misma petición que resuelve el audio, ~0,1 s cada
/// una), por lotes y solo de las filas que se están viendo: una lista de cien
/// canciones no lanza cien peticiones, y una fila que se va antes de que le
/// toque ni siquiera se pide.
class TrackViews {
  TrackViews._();

  static final instance = TrackViews._();

  static const _channel = MethodChannel('com.mysic/asmr');

  /// Cuántas se piden por lote.
  static const batch = 12;

  /// Cuánto se espera para juntar las filas que aparecen a la vez.
  static const _gather = Duration(milliseconds: 150);

  final _known = <String, int>{};
  final _notifiers = <String, ValueNotifier<int?>>{};
  final _queue = <String>[];
  final _attempts = <String, int>{};
  Timer? _timer;
  bool _busy = false;

  /// Las visualizaciones de [videoId]; null hasta que llegan (o si no hay).
  /// Pide el dato si hace falta. Quien lo use debe avisar con [release] al irse.
  ValueListenable<int?> of(String videoId) {
    final notifier = _notifiers.putIfAbsent(
      videoId,
      () => ValueNotifier<int?>(_known[videoId]),
    );
    if (notifier.value == null && !_queue.contains(videoId)) {
      final tries = _attempts[videoId] ?? 0;
      if (tries < 2) {
        _queue.add(videoId);
        _schedule();
      }
    }
    return notifier;
  }

  /// La fila ya no está a la vista: si no se había pedido todavía, no se pide.
  void release(String videoId) => _queue.remove(videoId);

  void _schedule() {
    if (_busy || _timer != null || _queue.isEmpty) return;
    _timer = Timer(_gather, () {
      _timer = null;
      unawaited(_flush());
    });
  }

  Future<void> _flush() async {
    if (_busy || _queue.isEmpty) return;
    _busy = true;
    // Las últimas en aparecer primero: son las que el usuario tiene delante.
    final ids = <String>[];
    while (_queue.isNotEmpty && ids.length < batch) {
      ids.add(_queue.removeLast());
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'viewCounts',
        {'ids': ids},
      );
      for (final id in ids) {
        final value = raw?[id];
        _attempts[id] = (_attempts[id] ?? 0) + 1;
        if (value is num) {
          _known[id] = value.toInt();
          _notifiers[id]?.value = value.toInt();
        }
      }
    } on Object {
      // Sin la capa nativa (pruebas) o sin internet: las filas siguen sin dato.
      for (final id in ids) {
        _attempts[id] = (_attempts[id] ?? 0) + 1;
      }
    } finally {
      _busy = false;
      _schedule();
    }
  }

  @visibleForTesting
  void reset() {
    _known.clear();
    _notifiers.clear();
    _queue.clear();
    _attempts.clear();
    _timer?.cancel();
    _timer = null;
    _busy = false;
  }
}

/// El renglón de abajo de una fila de canción: el artista (o lo que sea) y, a
/// su derecha, las visualizaciones cuando llegan. El texto largo se acorta
/// primero: las visualizaciones siempre se ven enteras.
class SubtitleWithViews extends StatefulWidget {
  const SubtitleWithViews({
    super.key,
    required this.subtitle,
    required this.videoId,
    this.style,
  });

  final String subtitle;

  /// El identificador de YouTube de la canción; sin él solo se pinta el texto.
  final String? videoId;
  final TextStyle? style;

  @override
  State<SubtitleWithViews> createState() => _SubtitleWithViewsState();
}

class _SubtitleWithViewsState extends State<SubtitleWithViews> {
  ValueListenable<int?>? _views;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(SubtitleWithViews oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId) {
      _unwatch(oldWidget.videoId);
      _watch();
    }
  }

  void _watch() {
    final id = widget.videoId;
    _views = id == null || id.isEmpty ? null : TrackViews.instance.of(id);
  }

  void _unwatch(String? id) {
    if (id != null) TrackViews.instance.release(id);
  }

  @override
  void dispose() {
    _unwatch(widget.videoId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = Text(
      widget.subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
    final views = _views;
    if (views == null) return subtitle;
    return ValueListenableBuilder<int?>(
      valueListenable: views,
      builder: (context, count, _) => count == null
          ? subtitle
          : Row(
              children: [
                Flexible(child: subtitle),
                Text(' • ${formatViews(count)}', style: widget.style),
              ],
            ),
    );
  }
}
