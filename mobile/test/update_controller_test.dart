import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/settings/presentation/settings_screen.dart';
import 'package:mysic/features/updates/application/update_controller.dart';
import 'package:mysic/features/updates/data/update_backend.dart';
import 'package:mysic/features/updates/domain/update_logic.dart';
import 'package:mysic/features/updates/presentation/update_widgets.dart';

const _hexA =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _hexB =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

Map<String, Object?> _release(int code, {String sha = _hexA}) => {
  'tag_name': 'android-v$code',
  'name': 'Mysic Android 0.12.0',
  'draft': false,
  'prerelease': false,
  'body': '',
  'assets': [
    {
      'name': 'Mysic-android-$code.apk',
      'state': 'uploaded',
      'size': 1000,
      'browser_download_url':
          'https://github.com/jesustheprograme/Mysic/releases/download/'
          'android-v$code/Mysic-android-$code.apk',
      'digest': 'sha256:$sha',
    },
  ],
};

class _FakeBackend implements UpdateBackend {
  InstalledVersion? version = const InstalledVersion(
    name: '0.11.2',
    code: 4029,
  );
  Object? releases = <Object?>[];
  Object? fetchError;
  int fetches = 0;
  int? lastCheck;
  String fileSha = _hexA;
  Object? installError;
  InstallOutcome outcome = InstallOutcome.success;
  Completer<InstallOutcome>? installGate;
  final downloaded = <String>[];
  final installedPaths = <String>[];
  int discards = 0;

  @override
  Future<InstalledVersion?> installed() async => version;

  @override
  Future<Object?> fetchReleases() async {
    fetches++;
    if (fetchError != null) throw fetchError!;
    return releases;
  }

  @override
  Future<List<int>> fetchBytes(String url) async => const [];

  @override
  Future<String> download(
    AppUpdate update,
    void Function(int received, int total) onProgress,
  ) async {
    downloaded.add(update.apkUrl);
    onProgress(500, 1000);
    onProgress(1000, 1000);
    return '/cache/update/${update.apkName}';
  }

  @override
  Future<String> sha256Of(String path) async => fileSha;

  @override
  Future<void> discardDownloads() async => discards++;

  @override
  Future<InstallOutcome> install(String path) async {
    installedPaths.add(path);
    if (installError != null) throw installError!;
    return installGate?.future ?? Future.value(outcome);
  }

  @override
  Future<int?> lastCheckMs() async => lastCheck;

  @override
  Future<void> saveLastCheck(int ms) async => lastCheck = ms;
}

void main() {
  late _FakeBackend backend;
  late ProviderContainer container;
  var now = DateTime(2026, 11, 29, 12);

  UpdateState state() => container.read(updateControllerProvider);
  UpdateController controller() =>
      container.read(updateControllerProvider.notifier);

  setUp(() {
    backend = _FakeBackend();
    now = DateTime(2026, 11, 29, 12);
    container = ProviderContainer(
      overrides: [
        updateBackendProvider.overrideWithValue(backend),
        updateClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
  });

  test('la comprobación silenciosa encuentra la versión nueva', () async {
    backend.releases = [_release(4160)];
    await controller().checkQuiet();
    expect(state().phase, UpdatePhase.available);
    expect(state().update!.versionCode, 4160);
    expect(state().showsBanner, isTrue);
    expect(state().installed!.code, 4029);
    expect(backend.lastCheck, now.millisecondsSinceEpoch);
  });

  test('la silenciosa calla si falla y no gasta el turno', () async {
    backend.fetchError = StateError('sin red');
    await controller().checkQuiet();
    expect(state().phase, UpdatePhase.idle);
    expect(state().error, isNull);
    expect(state().showsBanner, isFalse);
    expect(backend.lastCheck, isNull);
  });

  test('la silenciosa no repite antes de 6 horas', () async {
    await controller().checkQuiet();
    expect(backend.fetches, 1);
    expect(state().phase, UpdatePhase.idle);

    backend.releases = [_release(4160)];
    now = now.add(const Duration(hours: 5, minutes: 59));
    await controller().checkQuiet();
    expect(backend.fetches, 1);
    expect(state().update, isNull);

    now = now.add(const Duration(minutes: 1));
    await controller().checkQuiet();
    expect(backend.fetches, 2);
    expect(state().update!.versionCode, 4160);
  });

  test(
    'al iniciar la app se comprueba aunque no hayan pasado 6 horas',
    () async {
      // La app consultó hace 10 minutos (otro arranque) y se cerró; después se
      // publicó la 4160.
      backend.lastCheck = now
          .subtract(const Duration(minutes: 10))
          .millisecondsSinceEpoch;
      backend.releases = [_release(4160)];
      await controller().checkQuiet();
      expect(backend.fetches, 1);
      expect(state().update!.versionCode, 4160);
      expect(state().showsBanner, isTrue);
    },
  );

  test('si la del arranque falla, se repite al volver a la app', () async {
    backend.lastCheck = now
        .subtract(const Duration(minutes: 10))
        .millisecondsSinceEpoch;
    backend.fetchError = StateError('sin red');
    await controller().checkQuiet();
    expect(backend.fetches, 1);
    backend
      ..fetchError = null
      ..releases = [_release(4160)];
    await controller().checkQuiet();
    expect(backend.fetches, 2);
    expect(state().update!.versionCode, 4160);
    // Ya consultó con éxito en este arranque: la siguiente espera 6 horas.
    await controller().checkQuiet();
    expect(backend.fetches, 2);
  });

  test('buscar desde Ajustes: al día, disponible y error', () async {
    await controller().checkNow();
    expect(state().phase, UpdatePhase.upToDate);

    backend.releases = [_release(4029), _release(4000)];
    await controller().checkNow();
    expect(state().phase, UpdatePhase.upToDate);
    expect(state().update, isNull);

    backend.releases = [_release(4160)];
    await controller().checkNow();
    expect(state().phase, UpdatePhase.available);

    backend.fetchError = const FormatException('x');
    await controller().checkNow();
    expect(state().phase, UpdatePhase.checkFailed);
    expect(state().error, isNotEmpty);
  });

  test('sin versión instalada legible, Ajustes lo dice', () async {
    backend.version = null;
    await controller().checkNow();
    expect(state().phase, UpdatePhase.checkFailed);
    expect(state().error, 'No se pudo leer la versión instalada.');
    expect(backend.fetches, 0);
  });

  test('«Ahora no» esconde el aviso pero la versión sigue ahí', () async {
    backend.releases = [_release(4160)];
    await controller().checkQuiet();
    controller().dismiss();
    expect(state().showsBanner, isFalse);
    expect(state().phase, UpdatePhase.available);
    expect(state().update!.versionCode, 4160);

    // Volver a encontrar la misma no la resucita; una más nueva, sí.
    await controller().checkNow();
    expect(state().showsBanner, isFalse);
    backend.releases = [_release(4200)];
    await controller().checkNow();
    expect(state().showsBanner, isTrue);
  });

  test('actualizar descarga, comprueba la huella e instala', () async {
    backend.releases = [_release(4160)];
    await controller().checkNow();
    backend.installGate = Completer();
    final phases = <UpdatePhase>[];
    container.listen(
      updateControllerProvider,
      (_, next) => phases.add(next.phase),
    );
    final done = controller().install();
    await pumpEventQueue();
    expect(state().phase, UpdatePhase.installing);
    expect(backend.installedPaths, ['/cache/update/Mysic-android-4160.apk']);
    expect(
      phases,
      containsAllInOrder([
        UpdatePhase.downloading,
        UpdatePhase.verifying,
        UpdatePhase.installing,
      ]),
    );

    // Un segundo toque mientras tanto no lanza otra instalación.
    await controller().install();
    expect(backend.downloaded, hasLength(1));

    backend.installGate!.complete(InstallOutcome.cancelled);
    await done;
    expect(state().phase, UpdatePhase.available);
    expect(state().error, isNull);
  });

  test('si la huella no coincide no se instala', () async {
    backend.releases = [_release(4160)];
    await controller().checkNow();
    backend.fileSha = _hexB;
    await controller().install();
    expect(state().phase, UpdatePhase.installFailed);
    expect(state().error, contains('no coincide'));
    expect(backend.installedPaths, isEmpty);
    expect(backend.discards, 1);
    expect(state().showsBanner, isTrue);
  });

  test('el motivo del instalador llega al usuario', () async {
    backend.releases = [_release(4160)];
    await controller().checkNow();
    backend.installError = const UpdateFailure('Firma distinta.');
    await controller().install();
    expect(state().phase, UpdatePhase.installFailed);
    expect(state().error, 'Firma distinta.');
    expect(state().update!.versionCode, 4160);
  });

  test('al instalar se usa lo publicado en ese momento', () async {
    backend.releases = [_release(4160)];
    await controller().checkNow();
    backend.releases = [_release(4200, sha: _hexB), _release(4160)];
    backend.fileSha = _hexB;
    await controller().install();
    expect(backend.installedPaths, ['/cache/update/Mysic-android-4200.apk']);
  });

  testWidgets('Ajustes › Acerca de y el aviso', (tester) async {
    backend.releases = [_release(4160)];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SettingGroup(
                title: 'Acerca de',
                children: [InstalledVersionTile(), CheckUpdatesTile()],
              ),
            ),
            bottomNavigationBar: UpdateBanner(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('ACERCA DE'), findsOneWidget);
    expect(find.text('0.11.2 (código 4029)'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);

    await tester.tap(find.text('Buscar actualizaciones'));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('La versión 0.12.0 está disponible'), findsOneWidget);
    // El modal, en el centro, con «Actualizar» y la X para cerrarlo.
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Nueva versión disponible'), findsOneWidget);
    expect(
      find.text('Mysic 0.12.0 ya está lista para instalar.'),
      findsOneWidget,
    );
    expect(find.text('Actualizar'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Cerrar'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Actualizar'), findsOneWidget);

    // Desde Ajustes: el fallo vuelve a abrir el modal con «Reintentar».
    backend.fileSha = _hexB;
    await tester.tap(find.text('Actualizar'));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.textContaining('No se pudo actualizar: '), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Reintentar'), findsNWidgets(2));
    expect(backend.installedPaths, isEmpty);

    // Atrás también lo cierra.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  test('la X durante la descarga solo esconde el modal', () async {
    backend.releases = [_release(4160)];
    await controller().checkNow();
    final installing = controller().install();
    expect(state().busy, isTrue);
    controller().dismiss();
    expect(state().busy, isTrue);
    expect(state().showsBanner, isFalse);
    await installing;
    expect(backend.installedPaths, isNotEmpty);
  });
}
