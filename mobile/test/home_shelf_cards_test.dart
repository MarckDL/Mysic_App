import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/connected_library/domain/music_mode.dart';
import 'package:mysic/features/connected_library/presentation/home_shelf_cards.dart';
import 'package:mysic/features/search/data/track_views.dart';

MusicTrack _track(String id, String title, {String? views}) => MusicTrack(
  id,
  title,
  'Artista $id',
  200,
  false,
  null,
  nativePlayback: true,
  viewsText: views,
);

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(useMaterial3: true),
  home: Scaffold(
    body: Padding(padding: const EdgeInsets.all(12), child: child),
  ),
);

void main() {
  setUp(() => TrackViews.instance.reset());

  group('detección de estantes', () {
    test('«Mixes de canciones» y sus nombres en otros idiomas', () {
      for (final title in [
        'Mixes de canciones',
        'Song mixes',
        'Quick picks',
        'Selecciones rápidas',
        '  mixes DE canciones ',
        'Schnellauswahl',
      ]) {
        expect(isMixShelf(title), isTrue, reason: title);
      }
      expect(isMixShelf('De tu biblioteca'), isFalse);
      expect(isMixShelf('Vuelve a escucharlo'), isFalse);
      expect(isMixShelf(null), isFalse);
    });

    test('«De tu biblioteca» y sus nombres en otros idiomas', () {
      for (final title in [
        'De tu biblioteca',
        'From your library',
        'Aus deiner Mediathek',
        'DE TU BIBLIOTECA',
      ]) {
        expect(isLibraryShelf(title), isTrue, reason: title);
      }
      expect(isLibraryShelf('De la comunidad'), isTrue);
      expect(isLibraryShelf('From the community'), isTrue);
      expect(isLibraryShelf('Mixes de canciones'), isFalse);
      expect(isLibraryShelf(null), isFalse);
    });
  });

  group('tarjeta de «De tu biblioteca»', () {
    final playlist = const MusicPlaylist(
      'PLaaaaaaaaaa',
      'Buenas canciones',
      false,
      trackCount: 34,
    );

    testWidgets(
      'portada y título a la izquierda, tres canciones a la derecha',
      (tester) async {
        final tracks = [
          _track('aaaaaaaaaaa', 'Uno', views: '492 k reproducciones'),
          _track('bbbbbbbbbbb', 'Dos', views: '1,5 M reproducciones'),
          _track('ccccccccccc', 'Tres'),
          _track('ddddddddddd', 'Cuatro'),
        ];
        await tester.pumpWidget(
          _host(
            LibraryMixShelf(
              entries: [playlist],
              preview: (_) async => tracks,
              onOpen: (_) {},
              onPlay: (_) {},
              onTrack: (_, _) {},
              onHold: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Buenas canciones'), findsOneWidget);
        expect(find.text('34 canciones'), findsOneWidget);
        // Solo las tres primeras.
        expect(find.text('Uno'), findsOneWidget);
        expect(find.text('Dos'), findsOneWidget);
        expect(find.text('Tres'), findsOneWidget);
        expect(find.text('Cuatro'), findsNothing);
        // La portada (a la izquierda) está antes que las canciones.
        expect(
          tester.getTopLeft(find.text('Buenas canciones')).dx,
          lessThan(tester.getTopLeft(find.text('Uno')).dx),
        );
        // Las reproducciones que trajo YouTube se ven sin pedir nada.
        expect(find.textContaining('492 k'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('playlists y álbumes comparten carrusel, en el orden de YouTube', (
      tester,
    ) async {
      const album = MusicAlbum(
        'MPREbbbbbbbbb',
        'Joepo 1981Khz',
        detail: 'Álbum',
        artist: 'Joepo',
      );
      final asked = <String>[];
      final opened = <String>[];
      await tester.pumpWidget(
        _host(
          LibraryMixShelf(
            entries: [playlist, album],
            preview: (item) async {
              asked.add(item.id);
              return [_track('aaaaaaaaaaa', 'Pista de ${item.title}')];
            },
            onOpen: (item) => opened.add(item.id),
            onPlay: (_) {},
            onTrack: (_, _) {},
            onHold: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Buenas canciones'), findsOneWidget);
      expect(asked, contains('PLaaaaaaaaaa'));
      // El álbum es la segunda tarjeta del mismo carrusel (a la derecha).
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Joepo 1981Khz'), findsOneWidget);
      expect(find.text('Álbum • Joepo'), findsOneWidget);
      expect(find.text('Pista de Joepo 1981Khz'), findsOneWidget);
      expect(asked, contains('MPREbbbbbbbbb'));
      await tester.tap(find.text('Joepo 1981Khz'));
      expect(opened, ['MPREbbbbbbbbb']);
    });

    testWidgets(
      'tocar una canción la reproduce con la playlist; mantener abre opciones',
      (tester) async {
        final tracks = [
          _track('aaaaaaaaaaa', 'Uno'),
          _track('bbbbbbbbbbb', 'Dos'),
        ];
        MusicTrack? tapped;
        List<MusicTrack>? queue;
        MusicTrack? held;
        List<MusicTrack>? played;
        await tester.pumpWidget(
          _host(
            LibraryMixShelf(
              entries: [playlist],
              preview: (_) async => tracks,
              onOpen: (_) {},
              onPlay: (list) => played = list,
              onTrack: (track, list) {
                tapped = track;
                queue = list;
              },
              onHold: (track) => held = track,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Dos'));
        expect(tapped?.id, 'bbbbbbbbbbb');
        expect(queue, hasLength(2));
        await tester.longPress(find.text('Uno'));
        expect(held?.id, 'aaaaaaaaaaa');
        await tester.tap(find.bySemanticsLabel('Reproducir playlist'));
        expect(played, hasLength(2));
      },
    );

    testWidgets('con una sola canción queda arriba, no centrada en el hueco', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          LibraryMixShelf(
            entries: [playlist],
            preview: (_) async => [_track('aaaaaaaaaaa', 'Única')],
            onOpen: (_) {},
            onPlay: (_) {},
            onTrack: (_, _) {},
            onHold: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final cardTop = tester.getTopLeft(find.byType(LibraryMixCard)).dy;
      final rowTop = tester.getTopLeft(find.text('Única')).dy;
      // Primera fila: bajo el relleno de la tarjeta, no a media altura (~100 px).
      expect(rowTop - cardTop, lessThan(40));
      // La fila pide sus visualizaciones en un lote (150 ms): se deja correr.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets(
      'si no se pueden traer las canciones se ofrece abrir la playlist',
      (tester) async {
        var opened = 0;
        await tester.pumpWidget(
          _host(
            LibraryMixShelf(
              entries: [playlist],
              preview: (_) =>
                  Future<List<MusicTrack>>.error(Exception('sin red')),
              onOpen: (_) => opened++,
              onPlay: (_) {},
              onTrack: (_, _) {},
              onHold: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Abre la playlist para ver sus canciones'),
          findsOneWidget,
        );
        // El botón de reproducir, sin canciones, abre la playlist.
        await tester.tap(find.bySemanticsLabel('Reproducir playlist'));
        expect(opened, 1);
      },
    );

    testWidgets('mientras llegan las canciones se ve el esqueleto', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          LibraryMixShelf(
            entries: [playlist],
            preview: (_) => Future<List<MusicTrack>>.delayed(
              const Duration(seconds: 5),
              () => [_track('aaaaaaaaaaa', 'Uno')],
            ),
            onOpen: (_) {},
            onPlay: (_) {},
            onTrack: (_, _) {},
            onHold: (_) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Buenas canciones'), findsOneWidget);
      expect(find.text('Uno'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('Uno'), findsOneWidget);
      // La fila que acaba de aparecer pide sus visualizaciones en un lote
      // (150 ms): se deja correr para no terminar con un temporizador vivo.
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('visualizaciones', () {
    testWidgets(
      'con el dato de YouTube no se pide nada y entra de izquierda a derecha',
      (tester) async {
        var requested = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(const MethodChannel('com.mysic/asmr'), (
              call,
            ) async {
              requested = true;
              return <String, Object?>{};
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel('com.mysic/asmr'),
                null,
              ),
        );
        await tester.pumpWidget(
          _host(
            const SubtitleWithViews(
              subtitle: 'Pizzicato Five',
              videoId: 'aaaaaaaaaaa',
              viewsText: '5,1 M reproducciones',
            ),
          ),
        );
        // Al empezar la entrada, lo que se ve del número es menos que al final.
        await tester.pump(const Duration(milliseconds: 60));
        final early = tester.getSize(find.byType(RevealFromLeft).first).width;
        await tester.pumpAndSettle();
        final late = tester.getSize(find.byType(RevealFromLeft).first).width;
        expect(early, lessThan(late));
        expect(find.text('Pizzicato Five'), findsOneWidget);
        expect(find.textContaining('5,1 M'), findsOneWidget);
        expect(find.textContaining('reproducciones'), findsOneWidget);
        expect(requested, isFalse);
      },
    );

    testWidgets('con poco sitio mandan el artista y el número; la palabra se '
        'acorta con «…»', (tester) async {
      Future<void> pump(double width, String artist) async {
        await tester.pumpWidget(
          _host(
            SizedBox(
              width: width,
              child: SubtitleWithViews(
                subtitle: artist,
                videoId: 'bbbbbbbbbbb',
                viewsText: '2,7 K visualizaciones',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // Cabe todo.
      await pump(400, 'Glenda Bello');
      expect(find.textContaining('visualizaciones'), findsOneWidget);
      // Artista entero y número; de la palabra solo lo que quepa.
      await pump(150, 'Glenda Bello');
      expect(find.text('Glenda Bello'), findsOneWidget);
      expect(find.textContaining('2,7 K'), findsOneWidget);
      // Artista largo: el número se ve siempre y se recorta el artista.
      await pump(150, 'Un artista con un nombre larguísimo de verdad');
      expect(find.textContaining('2,7 K'), findsOneWidget);
      expect(find.textContaining('visualizaciones'), findsNothing);
    });

    test('separa el número de la palabra', () {
      expect(splitViews('2,7 K visualizaciones').number, '2,7 K');
      expect(splitViews('2,7 K visualizaciones').word, 'visualizaciones');
      expect(splitViews('15 visualizaciones').number, '15');
      expect(splitViews('1,2 mil M visualizaciones').number, '1,2 mil M');
      expect(splitViews('1 M reproducciones').word, 'reproducciones');
    });

    testWidgets(
      'sin artista las visualizaciones van solas, sin punto delante',
      (tester) async {
        await tester.pumpWidget(
          _host(
            const SubtitleWithViews(
              subtitle: '',
              videoId: 'ccccccccccc',
              viewsText: '334 K visualizaciones',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('334 K'), findsOneWidget);
        expect(find.text(' visualizaciones'), findsOneWidget);
        expect(find.textContaining('•'), findsNothing);
      },
    );

    testWidgets('la segunda vez que se enseña el mismo número ya no anima', (
      tester,
    ) async {
      Widget row() => _host(
        const SubtitleWithViews(
          subtitle: 'Artista',
          videoId: 'bbbbbbbbbbb',
          viewsText: '1 M reproducciones',
        ),
      );
      await tester.pumpWidget(row());
      await tester.pumpAndSettle();
      // Se reconstruye la fila (p. ej. al volver a la pantalla).
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(row());
      await tester.pump();
      final width = tester
          .getSize(find.textContaining('1 M'))
          .width;
      expect(width, greaterThan(0));
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
