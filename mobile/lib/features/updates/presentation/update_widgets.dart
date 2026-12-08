import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/offline_mode.dart';
import '../application/update_controller.dart';

/// Lo que se está haciendo con la descarga, en una frase.
String _progressText(UpdateState state) {
  switch (state.phase) {
    case UpdatePhase.downloading:
      final progress = state.progress;
      return progress == null
          ? 'Descargando…'
          : 'Descargando… ${(progress * 100).round()} %';
    case UpdatePhase.verifying:
      return 'Comprobando la descarga…';
    case UpdatePhase.installing:
      return 'Esperando al instalador del sistema…';
    case _:
      return '';
  }
}

/// Barra de avance: con porcentaje al descargar, indeterminada después.
class _UpdateProgressBar extends StatelessWidget {
  const _UpdateProgressBar({required this.state});

  final UpdateState state;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: LinearProgressIndicator(
      minHeight: 4,
      value: state.phase == UpdatePhase.downloading ? state.progress : null,
    ),
  );
}

/// Hace la comprobación silenciosa al abrir la app y al volver a ella (el
/// controlador la limita a una cada 6 horas) y, cuando hay versión nueva, la
/// ofrece en un modal centrado: «Actualizar» la instala y la X lo cierra (la
/// versión sigue disponible en Ajustes). En el árbol no ocupa sitio.
class UpdateBanner extends ConsumerStatefulWidget {
  const UpdateBanner({super.key});

  @override
  ConsumerState<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends ConsumerState<UpdateBanner>
    with WidgetsBindingObserver {
  /// Global: el aviso se desmonta y se vuelve a montar (al abrir el teclado
  /// desaparece la barra inferior) y no debe abrir un segundo modal.
  static bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    ref.listenManual<bool>(
      updateControllerProvider.select((state) => state.showsBanner),
      (_, shows) {
        if (shows) _openDialog();
      },
      fireImmediately: true,
    );
  }

  void _openDialog() {
    if (_dialogOpen) return;
    _dialogOpen = true;
    // Tras el fotograma: no se puede abrir una ruta mientras se construye.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _dialogOpen = false;
        return;
      }
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const _UpdateDialog(),
        ).whenComplete(() => _dialogOpen = false),
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  void _check() {
    // Las pruebas no salen a la red, y «solo canciones descargadas» tampoco.
    if (!mounted ||
        OfflineMode.instance.active ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    unawaited(ref.read(updateControllerProvider.notifier).checkQuiet());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// El modal de versión nueva, en el centro de la pantalla. Sigue el estado del
/// actualizador (descarga, comprobación, fallo) y se cierra solo cuando ya no
/// hay nada que ofrecer. La X, o el botón Atrás, lo descartan: no vuelve a
/// salir para esta versión en esta sesión, pero Ajustes la sigue ofreciendo.
class _UpdateDialog extends ConsumerWidget {
  const _UpdateDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);
    ref.listen<bool>(
      updateControllerProvider.select((state) => state.showsBanner),
      (_, shows) {
        if (!shows && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
    );
    final update = state.update;
    final theme = Theme.of(context);
    final failed = state.phase == UpdatePhase.installFailed;
    return PopScope(
      // Atrás cuenta como la X. (Si el modal se cierra porque ya no hay nada
      // que ofrecer, el aviso ya no se ve y descartarlo no cambia nada.)
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && ref.read(updateControllerProvider).showsBanner) {
          controller.dismiss();
        }
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 12, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  tooltip: 'Cerrar',
                  icon: const Icon(Icons.close),
                  onPressed: controller.dismiss,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      failed ? Icons.error_outline : Icons.system_update_alt,
                      size: 48,
                      color: failed
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      failed
                          ? 'No se pudo actualizar'
                          : 'Nueva versión disponible',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      failed
                          ? state.error ?? ''
                          : state.busy
                          ? _progressText(state)
                          : 'Mysic ${update?.label ?? ''} ya está lista para '
                                'instalar.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (state.busy)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: _UpdateProgressBar(state: state),
                      )
                    else
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: controller.install,
                          child: Text(failed ? 'Reintentar' : 'Actualizar'),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fila de Ajustes con la versión instalada (nombre y código).
class InstalledVersionTile extends ConsumerWidget {
  const InstalledVersionTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = ref.watch(
      updateControllerProvider.select((state) => state.installed),
    );
    return ListTile(
      leading: const Icon(Icons.info_outline),
      title: const Text('Versión instalada'),
      subtitle: Text(
        installed == null
            ? 'Desconocida'
            : '${installed.name} (código ${installed.code})',
      ),
    );
  }
}

/// Fila de Ajustes «Buscar actualizaciones»: busca al tocarla y cuenta qué
/// encontró; si hay versión nueva, la instala desde aquí mismo.
class CheckUpdatesTile extends ConsumerWidget {
  const CheckUpdatesTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);
    final theme = Theme.of(context);
    final label = state.update?.label;
    final checking = state.phase == UpdatePhase.checking;

    final String subtitle;
    Widget? trailing;
    switch (state.phase) {
      case UpdatePhase.idle:
        subtitle = 'Toca para comprobar si hay una versión nueva';
      case UpdatePhase.checking:
        subtitle = 'Buscando…';
        trailing = const SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        );
      case UpdatePhase.upToDate:
        subtitle = 'Estás usando la última versión';
        trailing = const Icon(Icons.check_circle_outline);
      case UpdatePhase.available:
        subtitle = 'La versión $label está disponible';
        trailing = FilledButton(
          onPressed: controller.install,
          child: const Text('Actualizar'),
        );
      case UpdatePhase.downloading:
      case UpdatePhase.verifying:
      case UpdatePhase.installing:
        subtitle = 'Versión $label · ${_progressText(state)}';
      case UpdatePhase.checkFailed:
        subtitle = 'No se pudo comprobar: ${state.error}';
      case UpdatePhase.installFailed:
        subtitle = 'No se pudo actualizar: ${state.error}';
        trailing = FilledButton.tonal(
          onPressed: controller.install,
          child: const Text('Reintentar'),
        );
    }
    final failed =
        state.phase == UpdatePhase.checkFailed ||
        state.phase == UpdatePhase.installFailed;

    return ListTile(
      leading: const Icon(Icons.system_update_alt),
      title: const Text('Buscar actualizaciones'),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            subtitle,
            style: failed ? TextStyle(color: theme.colorScheme.error) : null,
          ),
          if (state.busy)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: _UpdateProgressBar(state: state),
            ),
        ],
      ),
      trailing: trailing,
      onTap: checking || state.busy ? null : controller.checkNow,
    );
  }
}
