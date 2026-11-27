import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/asmr/data/asmr_client.dart';
import 'package:mysic/features/asmr/data/asmr_playback.dart';
import 'package:mysic/features/asmr/presentation/asmr_mini_bar.dart';

AsmrVideo _video(int i) => AsmrVideo(
  id: 'video${i.toString().padLeft(6, '0')}',
  title: 'Vídeo $i',
  durationSeconds: 600,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final playback = AsmrPlayback.instance;

  setUp(() {
    // El vídeo no llega a cargarse (no hay capa nativa): lo que se prueba es
    // el gesto, no la reproducción.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.mysic/asmr'),
          (call) async => throw PlatformException(code: 'ASMR_FAILED'),
        );
    playback
      ..videos = [_video(0), _video(1), _video(2)]
      ..index = 1
      ..expanded = false;
  });

  tearDown(() async {
    await playback.close();
  });

  Future<void> pumpBar(WidgetTester tester) => tester.pumpWidget(
    const ProviderScope(
      child: MaterialApp(home: Scaffold(bottomNavigationBar: AsmrMiniBar())),
    ),
  );

  testWidgets('deslizar a la izquierda pasa al siguiente vídeo', (
    tester,
  ) async {
    await pumpBar(tester);
    expect(find.text('Vídeo 1'), findsOneWidget);
    await tester.fling(find.text('Vídeo 1'), const Offset(-300, 0), 1500);
    await tester.pump(const Duration(milliseconds: 100));
    expect(playback.index, 2);
  });

  testWidgets('deslizar a la derecha vuelve al vídeo anterior', (tester) async {
    await pumpBar(tester);
    await tester.fling(find.text('Vídeo 1'), const Offset(300, 0), 1500);
    await tester.pump(const Duration(milliseconds: 100));
    expect(playback.index, 0);
  });

  testWidgets('en el primero no hay anterior a donde ir', (tester) async {
    playback.index = 0;
    await pumpBar(tester);
    await tester.fling(find.text('Vídeo 0'), const Offset(300, 0), 1500);
    await tester.pump(const Duration(milliseconds: 100));
    expect(playback.index, 0);
  });

  testWidgets('en el último no hay siguiente a donde ir', (tester) async {
    playback.index = 2;
    await pumpBar(tester);
    await tester.fling(find.text('Vídeo 2'), const Offset(-300, 0), 1500);
    await tester.pump(const Duration(milliseconds: 100));
    expect(playback.index, 2);
  });

  testWidgets('deslizar hacia abajo no elimina la barra ni el vídeo', (
    tester,
  ) async {
    await pumpBar(tester);
    await tester.fling(find.text('Vídeo 1'), const Offset(0, 300), 1500);
    await tester.pump(const Duration(milliseconds: 100));
    expect(playback.active, isTrue);
    expect(playback.index, 1);
    expect(find.text('Vídeo 1'), findsOneWidget);
  });
}
