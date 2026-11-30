import 'dart:async';
import 'dart:math' as math;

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

/// Separa «2,7 K visualizaciones» en el número («2,7 K») y la palabra
/// («visualizaciones»), para poder acortar la palabra y no el número.
({String number, String word}) splitViews(String views) {
  final match = RegExp(
    r'^(\d[\d.,]*(?:\s?[A-Za-z]{1,3}\b){0,2})\s*(.*)$',
  ).firstMatch(views.trim());
  if (match == null) return (number: views, word: '');
  return (number: match.group(1)!, word: match.group(2)!);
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
  final _revealed = <String>{};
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

  /// Marca que [videoId] ya se enseñó con animación. Devuelve 	rue la primera
  /// vez: una fila que se vuelve a construir al desplazar no repite la entrada.
  bool firstReveal(String videoId) => _revealed.add(videoId);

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
    _revealed.clear();
    _notifiers.clear();
    _queue.clear();
    _attempts.clear();
    _timer?.cancel();
    _timer = null;
    _busy = false;
  }
}

/// El renglón de abajo de una fila de canción: el artista (o lo que sea) y, a
/// su derecha, las visualizaciones. El texto largo se acorta primero: las
/// visualizaciones siempre se ven enteras.
///
/// Si YouTube Music ya escribió las reproducciones en el subtítulo de la
/// canción ([viewsText]) se usan tal cual y no se pide nada. Si no, se piden
/// aparte (ver [TrackViews]) y llegan después de pintar la fila.
///
/// Aparecen deslizándose de izquierda a derecha desde el nombre del artista,
/// la primera vez que se enseñan.
class SubtitleWithViews extends StatefulWidget {
  const SubtitleWithViews({
    super.key,
    required this.subtitle,
    required this.videoId,
    this.viewsText,
    this.style,
  });

  final String subtitle;

  /// El identificador de YouTube de la canción; sin él solo se pinta el texto.
  final String? videoId;

  /// Las reproducciones tal como las escribe YouTube Music («492 k
  /// reproducciones»), si vinieron con la canción.
  final String? viewsText;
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
    if (oldWidget.videoId != widget.videoId ||
        oldWidget.viewsText != widget.viewsText) {
      _unwatch(oldWidget.videoId);
      _watch();
    }
  }

  void _watch() {
    final id = widget.videoId;
    final has = id != null && id.isNotEmpty;
    // Con el dato de YouTube a mano no se hace ninguna petición.
    _views = !has || widget.viewsText != null
        ? null
        : TrackViews.instance.of(id);
  }

  void _unwatch(String? id) {
    if (id != null) TrackViews.instance.release(id);
  }

  @override
  void dispose() {
    _unwatch(widget.videoId);
    super.dispose();
  }

  Widget _row(Text subtitle, String views) {
    final id = widget.videoId;
    final animate = id != null && TrackViews.instance.firstReveal(id);
    // Sin artista (algunas canciones de playlist no lo traen) no hay nada a la
    // izquierda: las visualizaciones van solas, sin un punto delante.
    final alone = widget.subtitle.trim().isEmpty;
    final parts = splitViews(views);
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double measure(String text) =>
        (TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: 1,
          textScaler: scaler,
          textDirection: direction,
        )..layout()).width;
    return LayoutBuilder(
      builder: (context, box) {
        final lead = alone ? '' : ' • ';
        final number = '$lead${parts.number}';
        final word = parts.word.isEmpty ? '' : ' ${parts.word}';
        final subtitleWidth = alone ? 0.0 : measure(widget.subtitle);
        final numberWidth = measure(number);
        final wordWidth = word.isEmpty ? 0.0 : measure(word);
        final room = box.maxWidth;
        // Primero el artista y el álbum; luego los números (siempre se ven) y,
        // si queda sitio, la palabra «visualizaciones»; si no, «…».
        final subtitleBox = math.min(
          subtitleWidth + 1,
          math.max(0.0, room - numberWidth),
        );
        final wordBox = math.max(0.0, room - subtitleBox - numberWidth);
        return Row(
          children: [
            if (!alone) SizedBox(width: subtitleBox, child: subtitle),
            RevealFromLeft(
              animate: animate,
              child: Text(number, maxLines: 1, softWrap: false, style: style),
            ),
            if (word.isNotEmpty && wordBox >= 8)
              RevealFromLeft(
                animate: animate,
                child: SizedBox(
                  width: math.min(wordBox, wordWidth + 1),
                  child: Text(
                    word,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = Text(
      widget.subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
    final text = widget.viewsText;
    if (text != null) return _row(subtitle, text);
    final views = _views;
    if (views == null) return subtitle;
    return ValueListenableBuilder<int?>(
      valueListenable: views,
      builder: (context, count, _) =>
          count == null ? subtitle : _row(subtitle, formatViews(count)),
    );
  }
}

/// Descubre [child] de izquierda a derecha, como si saliera de detrás de lo
/// que tiene a su izquierda, con un pequeño desplazamiento y un fundido. Con
/// `animate: false` aparece ya entero.
class RevealFromLeft extends StatefulWidget {
  const RevealFromLeft({
    super.key,
    required this.child,
    this.animate = true,
    this.duration = const Duration(milliseconds: 480),
  });

  final Widget child;
  final bool animate;
  final Duration duration;

  @override
  State<RevealFromLeft> createState() => _RevealFromLeftState();
}

class _RevealFromLeftState extends State<RevealFromLeft>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: widget.animate ? 0 : 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) unawaited(_controller.forward());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Con las animaciones desactivadas en el sistema aparece ya entero.
    if (!widget.animate || MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_controller.value);
        if (t >= 1) return child!;
        return ClipRect(
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: t,
            child: Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(-14 * (1 - t), 0),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}
