import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/playback/presentation/artwork_prefetch.dart';

void main() {
  List<String?> covers(int count) => [
    for (var i = 0; i < count; i++) 'https://img/$i',
  ];

  test(
    'precarga la que suena, ocho por delante y tres por detrás, de cerca a lejos',
    () {
      final urls = ArtworkPrefetch.urlsAround(covers(30), 10);
      expect(urls, [
        'https://img/10',
        'https://img/11',
        'https://img/9',
        'https://img/12',
        'https://img/8',
        'https://img/13',
        'https://img/7',
        'https://img/14',
        'https://img/15',
        'https://img/16',
        'https://img/17',
        'https://img/18',
      ]);
      // Se salta hacia delante: nada más allá de ocho delante ni de tres detrás.
      expect(urls, isNot(contains('https://img/19')));
      expect(urls, isNot(contains('https://img/6')));
    },
  );
  test('en los bordes de la cola solo toma lo que hay', () {
    expect(ArtworkPrefetch.urlsAround(covers(3), 0), [
      'https://img/0',
      'https://img/1',
      'https://img/2',
    ]);
    expect(ArtworkPrefetch.urlsAround(covers(3), -1), isEmpty);
    expect(ArtworkPrefetch.urlsAround(const [], 0), isEmpty);
  });

  test(
    'salta las canciones sin portada y no repite una portada compartida',
    () {
      expect(
        ArtworkPrefetch.urlsAround([
          'https://img/a',
          null,
          'https://img/a',
          '',
          'https://img/b',
        ], 2),
        ['https://img/a', 'https://img/b'],
      );
    },
  );
}
