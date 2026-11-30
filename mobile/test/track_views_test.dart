import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/search/data/track_views.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('formatViews', () {
    test('hasta 999 sin abreviar, y el singular', () {
      expect(formatViews(0), '0 visualizaciones');
      expect(formatViews(1), '1 visualización');
      expect(formatViews(2), '2 visualizaciones');
      expect(formatViews(999), '999 visualizaciones');
    });

    test('miles, millones y miles de millones, como YouTube en español', () {
      expect(formatViews(1000), '1 K visualizaciones');
      expect(formatViews(1500), '1,5 K visualizaciones');
      expect(formatViews(9990), '10 K visualizaciones');
      expect(formatViews(50411), '50 K visualizaciones');
      expect(formatViews(1234567), '1,2 M visualizaciones');
      expect(formatViews(48000000), '48 M visualizaciones');
      expect(formatViews(1200000000), '1,2 mil M visualizaciones');
    });

    test('en el borde sube de unidad en vez de decir «1000 K»', () {
      expect(formatViews(999499), '999 K visualizaciones');
      expect(formatViews(999999), '1 M visualizaciones');
      expect(formatViews(999999999), '1 mil M visualizaciones');
    });
  });

  group('TrackViews', () {
    const channel = MethodChannel('com.mysic/asmr');
    final asked = <List<String>>[];

    setUp(() {
      TrackViews.instance.reset();
      asked.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method != 'viewCounts') return null;
            final ids = ((call.arguments as Map)['ids'] as List).cast<String>();
            asked.add(ids);
            // La que acaba en «x» no tiene dato.
            return {
              for (final id in ids)
                if (!id.endsWith('x')) id: 1500,
            };
          });
    });

    test('junta las filas que aparecen a la vez en lotes de 12', () async {
      final ids = [
        for (var i = 0; i < 15; i++) 'cancion${i.toString().padLeft(4, '0')}',
      ];
      final views = [for (final id in ids) TrackViews.instance.of(id)];
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(asked, hasLength(2));
      expect(asked.first, hasLength(TrackViews.batch));
      expect(asked.last, hasLength(3));
      // Las últimas en aparecer (las que el usuario tiene delante) van primero.
      expect(asked.first.first, ids.last);
      expect(views.every((v) => v.value == 1500), isTrue);
    });

    test('lo ya sabido no se vuelve a pedir', () async {
      final first = TrackViews.instance.of('abcdefghijk');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(first.value, 1500);
      TrackViews.instance.of('abcdefghijk');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(asked, hasLength(1));
    });

    test('una fila que se va antes de que le toque no se pide', () async {
      TrackViews.instance.of('abcdefghijk');
      TrackViews.instance.release('abcdefghijk');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(asked, isEmpty);
    });

    test('sin dato se reintenta una vez y después se deja', () async {
      final none = TrackViews.instance.of('sin_datos_x');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(none.value, isNull);
      TrackViews.instance.of('sin_datos_x');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      TrackViews.instance.of('sin_datos_x');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(asked, hasLength(2));
    });
  });

  testWidgets('la fila muestra el artista y las visualizaciones a su lado', (
    tester,
  ) async {
    TrackViews.instance.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.mysic/asmr'),
          (call) async => {'abcdefghijk': 48000000},
        );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SubtitleWithViews(
            subtitle: 'Un artista con un nombre larguísimo para que se acorte',
            videoId: 'abcdefghijk',
          ),
        ),
      ),
    );
    // Antes de que lleguen, solo el artista.
    expect(find.textContaining('visualizaciones'), findsNothing);
    // El lote se junta 150 ms (reloj simulado) y después responde el canal.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.text(' • 48 M'), findsOneWidget);
    // Con un artista tan largo, el número se ve y la palabra no cabe.
    expect(find.text(' visualizaciones'), findsNothing);
    // Sin identificador (un archivo propio) solo se pinta el texto.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SubtitleWithViews(subtitle: 'Solo texto', videoId: null),
        ),
      ),
    );
    expect(find.text('Solo texto'), findsOneWidget);
    expect(find.textContaining('visualizaciones'), findsNothing);
  });
}
