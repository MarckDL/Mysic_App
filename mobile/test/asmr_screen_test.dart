import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/asmr/data/asmr_client.dart';
import 'package:mysic/features/asmr/presentation/asmr_screen.dart';

const _pageSize = 30;
const _pages = 5;

Map<String, Object?> _page(int page, {bool first = false}) => {
  if (first) 'name': 'Kaori Ino',
  'items': [
    for (var i = 0; i < _pageSize; i++)
      {
        'id': 'p${page}n$i'.padRight(11, '_'),
        'title': 'Vídeo $page-$i',
        'duration': 600 + i,
        'date': 'hace $page días',
      },
  ],
  'next': page < _pages - 1 ? 'token${page + 1}' : null,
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

  testWidgets(
    'bajando por la lista se piden todas las páginas, una tras otra',
    (tester) async {
      await AsmrClient.instance.refresh();
      await tester.pumpWidget(const MaterialApp(home: AsmrScreen()));
      await tester.pump(const Duration(milliseconds: 300));

      // Desplaza hasta el final una y otra vez, como un dedo.
      for (var i = 0; i < 80; i++) {
        await tester.fling(find.byType(ListView), const Offset(0, -2500), 6000);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
      }
      // El indicador de carga gira sin parar: no se puede esperar a «reposo».
      await tester.pump(const Duration(seconds: 1));

      expect(
        AsmrClient.instance.state.value!.videos,
        hasLength(_pageSize * _pages),
        reason: 'llamadas: $calls',
      );
      expect(AsmrClient.instance.state.value!.hasMore, isFalse);
    },
  );
}
