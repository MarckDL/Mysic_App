import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/playback/data/interruption_resume.dart';

void main() {
  test('un audio que pausa la música: al terminar se reanuda', () {
    final resume = InterruptionResume();
    expect(resume.begin(AudioInterruptionType.pause, playing: true), isTrue);
    expect(resume.pending, isTrue);
    expect(resume.end(AudioInterruptionType.pause), isTrue);
    expect(resume.pending, isFalse);
  });

  test('si ya estaba en pausa (la pausó la persona) no se reanuda', () {
    final resume = InterruptionResume();
    expect(resume.begin(AudioInterruptionType.pause, playing: false), isFalse);
    expect(resume.end(AudioInterruptionType.pause), isFalse);
  });

  test('si la persona toma el mando durante la interrupción, no se reanuda', () {
    final resume = InterruptionResume()
      ..begin(AudioInterruptionType.pause, playing: true)
      ..cancel();
    expect(resume.end(AudioInterruptionType.pause), isFalse);
  });

  test('si otra app se queda el audio para siempre (unknown) no se reanuda', () {
    final resume = InterruptionResume();
    expect(resume.begin(AudioInterruptionType.pause, playing: true), isTrue);
    expect(resume.end(AudioInterruptionType.unknown), isFalse);
    expect(resume.pending, isFalse);
  });

  test('una interrupción desconocida también pausa, pero no reanuda al acabar', () {
    final resume = InterruptionResume();
    expect(resume.begin(AudioInterruptionType.unknown, playing: true), isTrue);
    expect(resume.end(AudioInterruptionType.unknown), isFalse);
  });

  test('bajar el volumen (duck) no pausa ni reanuda nada', () {
    final resume = InterruptionResume();
    expect(resume.begin(AudioInterruptionType.duck, playing: true), isFalse);
    expect(resume.pending, isFalse);
    expect(resume.end(AudioInterruptionType.duck), isFalse);
  });

  test('dos interrupciones seguidas: se reanuda una sola vez', () {
    final resume = InterruptionResume();
    expect(resume.begin(AudioInterruptionType.pause, playing: true), isTrue);
    // La segunda empieza con la música ya pausada por la primera.
    expect(resume.begin(AudioInterruptionType.pause, playing: false), isFalse);
    expect(resume.pending, isTrue);
    expect(resume.end(AudioInterruptionType.pause), isTrue);
    expect(resume.end(AudioInterruptionType.pause), isFalse);
  });
}