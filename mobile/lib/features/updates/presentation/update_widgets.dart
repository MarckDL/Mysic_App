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

/// Aviso discreto de versión nueva, sobre el mini reproductor. No bloquea
/// nada: «Actualizar» la instala y «Ahora no» lo esconde. También hace la
/// comprobación silenciosa al abrir la app y al volver a ella (el controlador
/// la limita a una cada 6 horas).
class UpdateBanner extends ConsumerStatefulWidget {
  const UpdateBanner({super.key});

  @override
  ConsumerState<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends ConsumerState<UpdateBanner>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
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
  Widget build(BuildContext context) {
    final state = ref.watch(updateControllerProvider);
    final update = state.update;
    if (update == null || !state.showsBanner) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final controller = ref.read(updateControllerProvider.notifier);
    final failed = state.phase == UpdatePhase.installFailed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    failed ? Icons.error_outline : Icons.system_update_alt,
                    size: 20,
                    color: failed
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          failed
                              ? 'No se pudo actualizar'
                              : 'Mysic ${update.label} disponible',
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (failed || state.busy)
                          Text(
                            failed ? state.error ?? '' : _progressText(state),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (state.busy)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 10, 6, 4),
                  child: _UpdateProgressBar(state: state),
                )
              else
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: controller.dismiss,
                      child: const Text('Ahora no'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.tonal(
                      onPressed: controller.install,
                      child: Text(failed ? 'Reintentar' : 'Actualizar'),
                    ),
                  ],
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
