import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/core/network/offline_mode.dart';
import 'package:mysic/features/downloads/data/download_store.dart';
import 'package:mysic/features/lyrics/data/lyrics_repository.dart';
import 'package:mysic/features/lyrics/data/lyrics_sources.dart';
import 'package:mysic/features/lyrics/domain/lyrics_provider.dart';
import 'package:mysic/features/playback/domain/playback_source_resolver.dart';
import 'package:mysic/features/search/domain/catalog_track.dart';

const _track = CatalogTrack(
  id: 'youtube:abcdefghijk',
  title: 'Una canción',
  artistName: 'Artista',
  durationSeconds: 200,
);

Future<PlaybackSource> _noSource(String id, {bool refresh = false}) =>
    throw StateError('no debe resolverse');

/// Una fuente que cuenta las veces que se le pide y entrega [lrc].
class _CountingSource implements LyricsSource {
  _CountingSource(this.lrc);

  final String? lrc;
  int calls = 0;

  @override
  String get label => 'Prueba';

  @override
  Future<SongLyrics?> fetch(LyricsQuery query, {CancelToken? cancelToken}) {
    calls++;
    return Future.value(lrc == null ? null : SongLyrics.fromLrc(synced: lrc));
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    OfflineMode.instance.reset();
    dir = await Directory.systemTemp.createTemp('mysic_lyrics_test');
  });

  tearDown(() async {
    OfflineMode.instance.reset();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<DownloadStore> downloaded({DownloadLyricsFetcher? lyrics}) async {
    final store = DownloadStore.forTest(
      dir,
      fetcher: (id, resolve, target, onProgress) => target.writeAsBytes([1]),
      lyrics: lyrics,
    );
    await store.load();
    store.enqueue(_track, _noSource);
    while (store.isBusy('abcdefghijk')) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return store;
  }

  test('una canción descargada enseña su letra guardada sin pedirla', () async {
    final store = await downloaded(
      lyrics: (_) async => SongLyrics.fromLrc(synced: '[00:03.00]Guardada'),
    );
    final file = File('${dir.path}/abcdefghijk.lyrics.json');
    for (var i = 0; i < 400 && !file.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final source = _CountingSource('[00:01.00]De la red');
    final container = ProviderContainer(
      overrides: [
        lyricsDownloadsProvider.overrideWithValue(store),
        lyricsRepositoryProvider.overrideWithValue(LyricsRepository([source])),
      ],
    );
    addTearDown(container.dispose);
    // Sin conexión también.
    OfflineMode.instance.manual = true;
    final subscription = container.listen(
      trackLyricsProvider(_track),
      (_, _) {},
    );
    addTearDown(subscription.close);
    final lyrics = await container.read(trackLyricsProvider(_track).future);
    expect(lyrics?.lines.single.text, 'Guardada');
    expect(lyrics?.isSynced, isTrue);
    expect(source.calls, 0);
  });

  test('una descargada sin letra la guarda al verla con conexión', () async {
    final store = await downloaded();
    expect(await store.lyricsOf('abcdefghijk'), isNull);
    final source = _CountingSource('[00:01.00]De la red');
    final container = ProviderContainer(
      overrides: [
        lyricsDownloadsProvider.overrideWithValue(store),
        lyricsRepositoryProvider.overrideWithValue(LyricsRepository([source])),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(
      trackLyricsProvider(_track),
      (_, _) {},
    );
    addTearDown(subscription.close);
    final lyrics = await container.read(trackLyricsProvider(_track).future);
    expect(lyrics?.lines.single.text, 'De la red');
    expect(source.calls, 1);
    SongLyrics? saved;
    for (var i = 0; i < 400 && saved == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      saved = await store.lyricsOf('abcdefghijk');
    }
    expect(saved?.lines.single.text, 'De la red');
  });
}
