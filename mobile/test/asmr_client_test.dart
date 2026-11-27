import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/asmr/data/asmr_client.dart';

/// Un canal de 5 páginas de 2 vídeos: la primera con `channel` y las demás con
/// `more`, cada una con el `next` de la siguiente (null en la última).
Map<String, Object?> _page(int page, {bool first = false}) => {
  if (first) 'name': '♥《Kaori Ino》♥',
  if (first) 'avatar': 'https://yt3.ggpht.com/a.jpg',
  'items': [
    for (var i = 0; i < 2; i++)
      {
        'id': 'v${page}x$i'.padRight(11, '_'),
        'title': 'Vídeo $page-$i',
        'duration': 600 + i,
        'date': 'hace $page días',
      },
  ],
  'next': page < 4 ? 'token${page + 1}' : null,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <String>[];

  setUp(() {
    calls.clear();
    AsmrClient.instance.state.value = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.mysic/asmr'), (
          call,
        ) async {
          calls.add(call.method);
          if (call.method == 'channel') return _page(0, first: true);
          if (call.method == 'more') {
            final token = (call.arguments as Map)['token'] as String;
            return _page(int.parse(token.substring(5)));
          }
          return null;
        });
  });

  test('cleanName quita los adornos del nombre del canal', () {
    expect(cleanName('♥《Kaori Ino》♥'), 'Kaori Ino');
    expect(cleanName('  '), 'ASMR');
    expect(cleanName(null), 'ASMR');
    expect(cleanName('Ñandú_01'), 'Ñandú_01');
  });

  test(
    'carga la primera página y después una por petición, hasta el final',
    () async {
      final client = AsmrClient.instance;
      // Un canal nuevo en cada prueba (el cliente es único en la app).
      final first = await client.refresh();
      expect(first.videos, hasLength(2));
      expect(first.hasMore, isTrue);
      expect(first.name, 'Kaori Ino');

      for (var page = 1; page <= 4; page++) {
        await client.loadMore();
        expect(client.state.value!.videos, hasLength(2 * (page + 1)));
      }
      expect(client.state.value!.hasMore, isFalse);
      expect(calls, ['channel', 'more', 'more', 'more', 'more']);

      // Sin más páginas no hace ninguna petición.
      await client.loadMore();
      expect(calls, hasLength(5));
    },
  );

  test('loadAll trae todas las páginas que faltan', () async {
    final client = AsmrClient.instance;
    await client.refresh();
    final all = await client.loadAll();
    expect(all!.videos, hasLength(10));
    expect(all.hasMore, isFalse);
  });

  test('una página que falla no deja el cliente bloqueado', () async {
    final client = AsmrClient.instance;
    await client.refresh();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.mysic/asmr'), (
          call,
        ) async {
          calls.add(call.method);
          if (call.method == 'more') {
            throw PlatformException(code: 'ASMR_FAILED');
          }
          return null;
        });
    await client.loadMore();
    expect(client.state.value!.videos, hasLength(2));
    // El fallo se ve (la lista enseña «Reintentar», no gira para siempre).
    expect(client.pageFailed.value, isTrue);
    // Y vuelve a intentarlo después.
    await client.loadMore();
    expect(calls.where((c) => c == 'more'), hasLength(2));
  });
}
