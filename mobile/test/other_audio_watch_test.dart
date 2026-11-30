import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/playback/data/other_audio_watch.dart';

OtherAudioWatch _watch(List<bool> script) {
  var i = 0;
  return OtherAudioWatch(
    isActive: () async => script[i < script.length ? i++ : script.length - 1],
  );
}

Future<void> _elapse(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 2; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
}

void main() {
  testWidgets('reanuda cuando la otra app suena y luego calla', (tester) async {
    var resumed = 0;
    _watch([false, true, true, false, false, false]).start(
      stillWanted: () => true,
      onQuiet: () => resumed++,
    );
    await _elapse(tester, 10);
    expect(resumed, 1);
  });

  testWidgets('no reanuda si la otra app nunca sonó', (tester) async {
    var resumed = 0;
    final watch = _watch([false]);
    watch.start(stillWanted: () => true, onQuiet: () => resumed++);
    await _elapse(tester, 30);
    expect(resumed, 0);
    expect(watch.running, isFalse);
  });

  testWidgets('no reanuda si la persona tomó el mando', (tester) async {
    var resumed = 0, wanted = true;
    final watch = _watch([true, false, false, false]);
    watch.start(stillWanted: () => wanted, onQuiet: () => resumed++);
    await _elapse(tester, 1);
    wanted = false;
    await _elapse(tester, 10);
    expect(resumed, 0);
    expect(watch.running, isFalse);
  });
}
