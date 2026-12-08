import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/update_backend.dart';
import '../domain/update_logic.dart';

/// En qué anda el actualizador.
enum UpdatePhase {
  /// Todavía no se ha buscado nada (o la búsqueda silenciosa no encontró).
  idle,

  /// Búsqueda pedida desde Ajustes.
  checking,

  /// Se buscó y no hay nada más nuevo.
  upToDate,

  /// Hay una versión nueva esperando a que el usuario decida.
  available,

  downloading,
  verifying,

  /// El APK ya está en manos del instalador del sistema.
  installing,

  /// La búsqueda pedida desde Ajustes falló ([UpdateState.error]).
  checkFailed,

  /// La descarga, la comprobación o la instalación fallaron.
  installFailed,
}

class UpdateState {
  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.installed,
    this.update,
    this.progress,
    this.error,
    this.dismissed = false,
  });

  final UpdatePhase phase;

  /// La versión instalada, cuando ya se leyó.
  final InstalledVersion? installed;

  /// La versión nueva que se ofrece, si la hay.
  final AppUpdate? update;

  /// De 0 a 1 mientras se descarga; null si el servidor no dice el tamaño.
  final double? progress;

  /// El motivo del último fallo, listo para mostrarse.
  final String? error;

  /// El usuario pulsó «Ahora no»: el aviso se esconde, Ajustes la sigue
  /// ofreciendo.
  final bool dismissed;

  /// Descargando, comprobando o instalando.
  bool get busy =>
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.verifying ||
      phase == UpdatePhase.installing;

  /// Si el aviso discreto debe verse.
  bool get showsBanner =>
      update != null &&
      !dismissed &&
      (busy ||
          phase == UpdatePhase.available ||
          phase == UpdatePhase.installFailed);

  UpdateState _with({
    required UpdatePhase phase,
    AppUpdate? update,
    double? progress,
    String? error,
    bool? dismissed,
  }) => UpdateState(
    phase: phase,
    installed: installed,
    update: update,
    progress: progress,
    error: error,
    dismissed: dismissed ?? this.dismissed,
  );
}

/// De dónde salen las publicaciones y quién instala. Las pruebas lo cambian.
final updateBackendProvider = Provider<UpdateBackend>(
  (ref) => RealUpdateBackend(),
);

/// El reloj, para que las pruebas puedan moverlo.
final updateClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

/// Busca versiones nuevas de Mysic en GitHub y las instala cuando el usuario
/// lo pide. Las actualizaciones son siempre opcionales: nada se descarga ni se
/// instala sin que se pulse «Actualizar».
class UpdateController extends Notifier<UpdateState> {
  UpdateBackend get _backend => ref.read(updateBackendProvider);

  bool _quietRunning = false;

  @override
  UpdateState build() {
    // Tras devolver el estado inicial: antes no se puede leer `state`.
    unawaited(Future.microtask(_loadInstalled));
    return const UpdateState();
  }

  Future<InstalledVersion?> _loadInstalled() async {
    if (!ref.mounted) return null;
    final known = state.installed;
    if (known != null) return known;
    final installed = await _backend.installed();
    if (!ref.mounted) return null;
    if (installed != null && state.installed == null) {
      state = UpdateState(
        phase: state.phase,
        installed: installed,
        update: state.update,
        progress: state.progress,
        error: state.error,
        dismissed: state.dismissed,
      );
    }
    return installed;
  }

  /// La versión más nueva que se puede instalar sobre [installed], o null.
  Future<AppUpdate?> _find(InstalledVersion installed) async {
    final candidates = newerCandidates(
      await _backend.fetchReleases(),
      installedCode: installed.code,
    );
    return pickUpdate(candidates, _backend.fetchBytes);
  }

  /// Si ya se consultó con éxito en este arranque de la app.
  bool _launchChecked = false;

  /// Comprobación silenciosa. La primera de cada arranque de la app se hace
  /// siempre: antes también esperaba 6 horas desde la última consulta, y una
  /// versión publicada entre medias no se veía al abrir la app. Si esa falla
  /// (sin red) se repite al volver a la app. Las siguientes, al volver desde
  /// segundo plano, como mucho cada 6 horas. Un fallo no cambia nada a la
  /// vista; solo deja una línea de log.
  Future<void> checkQuiet() async {
    if (_quietRunning || state.busy || state.phase == UpdatePhase.checking) {
      return;
    }
    _quietRunning = true;
    try {
      final now = ref.read(updateClockProvider)().millisecondsSinceEpoch;
      if (_launchChecked) {
        final last = await _backend.lastCheckMs();
        if (!shouldCheckForUpdate(lastCheckMs: last, nowMs: now)) return;
      }
      final installed = await _loadInstalled();
      if (installed == null) return;
      final found = await _find(installed);
      _launchChecked = true;
      await _backend.saveLastCheck(now);
      if (!ref.mounted || found == null) return;
      if (state.busy || state.phase == UpdatePhase.checking) return;
      // La misma versión que ya se descartó no vuelve a avisar en esta sesión.
      final dismissed =
          state.dismissed && state.update?.versionCode == found.versionCode;
      state = state._with(
        phase: UpdatePhase.available,
        update: found,
        dismissed: dismissed,
      );
    } on Object catch (error) {
      debugPrint('update_check_failed: ${describeUpdateError(error)} ($error)');
    } finally {
      _quietRunning = false;
    }
  }

  /// «Buscar actualizaciones» de Ajustes: siempre consulta y cuenta el
  /// resultado, también cuando falla.
  Future<void> checkNow() async {
    if (state.busy || state.phase == UpdatePhase.checking) return;
    state = state._with(
      phase: UpdatePhase.checking,
      update: state.update,
      dismissed: state.dismissed,
    );
    try {
      final installed = await _loadInstalled();
      if (installed == null) {
        throw const UpdateFailure('No se pudo leer la versión instalada.');
      }
      final found = await _find(installed);
      await _backend.saveLastCheck(
        ref.read(updateClockProvider)().millisecondsSinceEpoch,
      );
      if (!ref.mounted) return;
      state = found == null
          ? state._with(phase: UpdatePhase.upToDate, dismissed: false)
          : state._with(
              phase: UpdatePhase.available,
              update: found,
              dismissed:
                  state.dismissed &&
                  state.update?.versionCode == found.versionCode,
            );
    } on Object catch (error) {
      debugPrint('update_check_failed: $error');
      if (!ref.mounted) return;
      state = state._with(
        phase: UpdatePhase.checkFailed,
        update: state.update,
        error: describeUpdateError(error),
      );
    }
  }

  /// La X del modal: lo esconde. La versión sigue disponible en Ajustes. Si ya
  /// se está descargando, la descarga sigue (el usuario eligió actualizar) y
  /// el instalador del sistema aparecerá al terminar; solo se oculta el modal.
  void dismiss() {
    if (state.update == null) return;
    if (state.busy) {
      state = state._with(
        phase: state.phase,
        update: state.update,
        progress: state.progress,
        dismissed: true,
      );
      return;
    }
    state = state._with(
      phase: UpdatePhase.available,
      update: state.update,
      dismissed: true,
    );
  }

  /// «Actualizar»: descarga el APK, comprueba su huella y, solo si coincide,
  /// se lo entrega al instalador del sistema.
  Future<void> install() async {
    final offered = state.update;
    if (offered == null || state.busy) return;
    state = state._with(
      phase: UpdatePhase.downloading,
      update: offered,
      progress: 0,
      dismissed: false,
    );
    var target = offered;
    try {
      // El aviso puede llevar horas a la vista: si desde entonces salió otra
      // versión o se reemplazó el APK, se usa lo que hay publicado ahora.
      final installed = state.installed;
      if (installed != null) {
        try {
          target = await _find(installed) ?? offered;
        } on Object catch (error) {
          debugPrint('update_refresh_failed: $error');
        }
      }
      if (!ref.mounted) return;
      state = state._with(
        phase: UpdatePhase.downloading,
        update: target,
        progress: 0,
      );
      var shown = 0;
      final path = await _backend.download(target, (received, total) {
        if (!ref.mounted || state.phase != UpdatePhase.downloading) return;
        final known = total > 0 ? total : (target.apkBytes ?? 0);
        if (known <= 0) {
          if (state.progress != null) {
            state = state._with(phase: UpdatePhase.downloading, update: target);
          }
          return;
        }
        final percent = (received * 100 ~/ known).clamp(0, 100);
        if (percent == shown) return;
        shown = percent;
        state = state._with(
          phase: UpdatePhase.downloading,
          update: target,
          progress: percent / 100,
        );
      });
      if (!ref.mounted) return;
      state = state._with(phase: UpdatePhase.verifying, update: target);
      final actual = await _backend.sha256Of(path);
      if (!sameSha256(actual, target.sha256)) {
        await _backend.discardDownloads();
        throw const UpdateFailure(
          'La descarga no coincide con la huella publicada, así que no se '
          'ha instalado nada. Inténtalo de nuevo.',
        );
      }
      if (!ref.mounted) return;
      state = state._with(phase: UpdatePhase.installing, update: target);
      final outcome = await _backend.install(path);
      // Una instalación correcta suele cerrar la app antes de llegar aquí.
      if (!ref.mounted) return;
      state = outcome == InstallOutcome.cancelled
          ? state._with(phase: UpdatePhase.available, update: target)
          : state._with(phase: UpdatePhase.upToDate);
    } on Object catch (error) {
      debugPrint('update_install_failed: $error');
      if (!ref.mounted) return;
      state = state._with(
        phase: UpdatePhase.installFailed,
        update: target,
        error: describeUpdateError(error),
      );
    }
  }
}
