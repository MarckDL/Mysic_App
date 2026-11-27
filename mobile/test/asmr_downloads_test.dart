import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/asmr/data/asmr_client.dart';
import 'package:mysic/features/asmr/data/asmr_downloads.dart';

const _video = AsmrVideo(
  id: 'abcdefghijk',
  title: 'Un vídeo largo',
  durationSeconds: 3 * 3600,
  views: '47 K visualizaciones',
  date: 'hace 5 días',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.mysic/asmr');
  final calls = <String>[];

  void mock(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call.method);
          return handler(call);
        });
  }

  setUp(() {
    calls.clear();
    AsmrDownloads.instance
      ..saved = const []
      ..active.clear();
  });

  test('las vistas y la fecha salen juntas, y faltan sin romper nada', () {
    expect(_video.meta, '47 K visualizaciones • hace 5 días');
    expect(
      const AsmrVideo(id: 'a', title: 'b', date: 'hace 1 día').meta,
      'hace 1 día',
    );
    expect(const AsmrVideo(id: 'a', title: 'b').meta, '');
    final parsed = AsmrVideo.fromMap({
      'id': 'abcdefghijk',
      'title': 'T',
      'duration': 600,
      'views': '1,2 M visualizaciones',
      'date': 'hace 2 años',
    });
    expect(parsed!.meta, '1,2 M visualizaciones • hace 2 años');
    expect(
      AsmrVideo.fromMap({'id': 'x', 'title': 'T', 'views': ' '})!.views,
      isNull,
    );
  });

  test(
    'details devuelve vistas, fecha y likes, y se pide una sola vez',
    () async {
      mock((call) async {
        expect(call.method, 'details');
        return {
          'views': '50.411 visualizaciones',
          'date': '21 nov 2026',
          'likes': '1,5 K',
        };
      });
      final first = await AsmrClient.instance.details('abcdefghijk');
      final again = await AsmrClient.instance.details('abcdefghijk');
      expect(first!.likes, '1,5 K');
      expect(first.meta, '50.411 visualizaciones • 21 nov 2026');
      expect(identical(first, again) || again!.likes == '1,5 K', isTrue);
      expect(calls, ['details']);
    },
  );

  test('details sin internet devuelve null y se vuelve a intentar', () async {
    mock((call) async => throw PlatformException(code: 'ASMR_FAILED'));
    expect(await AsmrClient.instance.details('zzzzzzzzzzz'), isNull);
    // Un microtask después se olvida el fallo.
    await Future<void>.delayed(Duration.zero);
    mock((call) async => {'likes': '9'});
    expect((await AsmrClient.instance.details('zzzzzzzzzzz'))!.likes, '9');
  });

  test(
    'una descarga se sigue hasta el final y queda guardada, sin límite de duración',
    () async {
      var polls = 0;
      mock((call) async {
        switch (call.method) {
          case 'download':
            final args = call.arguments as Map;
            expect(args['id'], 'abcdefghijk');
            // Tres horas de vídeo: nada lo rechaza.
            expect(args['duration'], 3 * 3600);
            return null;
          case 'downloadProgress':
            polls++;
            return polls == 1
                ? {
                    'abcdefghijk': {
                      'status': 'downloading',
                      'done': 50,
                      'total': 100,
                    },
                  }
                : <String, Object?>{};
          case 'downloads':
            return [
              {
                'id': 'abcdefghijk',
                'title': 'Un vídeo largo',
                'duration': 3 * 3600,
              },
            ];
        }
        return null;
      });
      final downloads = AsmrDownloads.instance;
      final result = downloads.download(_video, channelName: 'Kaori Ino');
      // Nada más empezar ya consta «en cola».
      expect(downloads.stateOf('abcdefghijk')!.phase, AsmrDownloadPhase.queued);
      expect(await result, isTrue);
      expect(downloads.isSaved('abcdefghijk'), isTrue);
      expect(downloads.stateOf('abcdefghijk'), isNull);
      expect(
        calls,
        containsAllInOrder(['download', 'downloadProgress', 'downloads']),
      );
    },
  );

  test('si la descarga falla, avisa con false y no queda guardada', () async {
    mock((call) async {
      if (call.method == 'download') return null;
      if (call.method == 'downloadProgress') {
        return <String, Object?>{};
      }
      return <Object?>[];
    });
    final ok = await AsmrDownloads.instance.download(
      const AsmrVideo(id: 'fffffffffff', title: 'Falla'),
      channelName: 'Kaori Ino',
    );
    expect(ok, isFalse);
    expect(AsmrDownloads.instance.isSaved('fffffffffff'), isFalse);
  });

  test('quitar una descarga la saca de lo guardado', () async {
    mock((call) async => null);
    AsmrDownloads.instance.saved = const [
      AsmrVideo(id: 'abcdefghijk', title: 'A'),
      AsmrVideo(id: 'bbbbbbbbbbb', title: 'B'),
    ];
    await AsmrDownloads.instance.remove('abcdefghijk');
    expect(AsmrDownloads.instance.saved.map((v) => v.id), ['bbbbbbbbbbb']);
    expect(calls, ['deleteDownload']);
  });
}
