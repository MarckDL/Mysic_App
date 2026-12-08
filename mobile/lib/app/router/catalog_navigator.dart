import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/offline_mode.dart';
import '../../core/settings/app_settings.dart';
import '../../features/asmr/data/asmr_playback.dart';
import '../../features/asmr/presentation/asmr_mini_bar.dart';
import '../../features/asmr/presentation/asmr_player_screen.dart';
import '../../features/asmr/presentation/asmr_screen.dart';
import '../../features/downloads/data/download_store.dart';
import '../../features/downloads/presentation/downloaded_collection_screen.dart';
import '../../features/downloads/presentation/downloads_screen.dart';
import '../../features/authentication/domain/mysic_profile.dart';
import '../../features/authentication/presentation/account_screen.dart';
import '../../features/connected_library/application/music_mode_controller.dart';
import '../../features/connected_library/domain/music_mode.dart';
import '../../features/connected_library/presentation/catalog_pages.dart';
import '../../features/connected_library/presentation/library_screen.dart'
    show LibraryTab, libraryTabRequests;
import '../../features/connected_library/presentation/music_mode_host.dart';
import '../../features/connected_library/presentation/mood_screen.dart';
import '../../features/connected_library/presentation/music_mode_screen.dart';
import '../../features/connected_library/presentation/search_screen.dart';
import '../../features/playback/application/playback_providers.dart';
import '../../features/playback/presentation/player_screen.dart';
import '../../features/playback/presentation/player_widgets.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/updates/presentation/update_widgets.dart';
import '../../features/ytm/data/liked_tracks.dart';
import '../adaptive_theme.dart';

// AuthGate elimina el navegador y su estado al cerrar sesión o cambiar de cuenta.
class CatalogNavigator extends ConsumerStatefulWidget {
  const CatalogNavigator({super.key, required this.profile});

  final MysicProfile profile;

  @override
  ConsumerState<CatalogNavigator> createState() => _CatalogNavigatorState();
}

class _CatalogNavigatorState extends ConsumerState<CatalogNavigator> {
  final _rootKey = GlobalKey<NavigatorState>();

  // La app puede abrir con el perfil guardado. Las páginas del router no se
  // reconstruyen al cambiar este widget, así que las que muestran el perfil
  // lo escuchan aquí y se actualizan cuando llega el verificado.
  late final _profile = ValueNotifier(widget.profile);

  @override
  void didUpdateWidget(CatalogNavigator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _profile.value = widget.profile;
  }

  /// El navegador de las páginas que van bajo la barra fija de abajo.
  final _frameKey = GlobalKey<NavigatorState>();

  /// La pestaña de las de abajo que está elegida (sigue marcada aunque haya
  /// una página abierta encima).
  final _tab = ValueNotifier<int>(0);

  static const _tabPaths = ['/', '/search', '/library'];

  /// Tocar una pestaña: si hay páginas abiertas encima, se cierran y se va a
  /// esa pestaña. Tocar Buscar estando ya en Buscar empieza una búsqueda nueva,
  /// como en Limusic.
  void _selectTab(int index) {
    final pageOnTop = _frameKey.currentState?.canPop() ?? false;
    if (!pageOnTop && index == 1 && _tab.value == 1) {
      searchTabReselected.value++;
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _tab.value = index;
    _router.go(_tabPaths[index]);
  }

  late final GoRouter _router = GoRouter(
    navigatorKey: _rootKey,
    initialLocation: '/',
    routes: [
      // Todas las páginas, salvo las de pantalla completa, van dentro de este
      // marco: la barra de abajo (vídeo minimizado, mini reproductor y
      // pestañas) vive en él una sola vez y no se mueve al navegar; las
      // páginas entran y salen por debajo, como en Limusic.
      ShellRoute(
        navigatorKey: _frameKey,
        builder: (context, state, child) =>
            _PlayerFrame(tab: _tab, onTab: _selectTab, child: child),
        routes: _framedRoutes,
      ),
      GoRoute(
        path: '/player',
        builder: (context, state) => const PlayerScreen(),
      ),
      GoRoute(
        path: '/asmr/watch',
        // La pantalla grande del vídeo en marcha; sin vídeo (p. ej. se cerró
        // desde la barra), la página del canal.
        builder: (context, state) => AsmrPlayback.instance.active
            ? const AsmrPlayerScreen()
            : const AsmrScreen(),
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('Mysic')),
      body: Center(
        child: TextButton(
          onPressed: () => context.go('/'),
          child: const Text('Volver al inicio'),
        ),
      ),
    ),
  );

  late final List<RouteBase> _framedRoutes = [
    StatefulShellRoute.indexedStack(
      builder: (context, state, shell) {
        // La pestaña elegida, para la barra fija (fuera de este árbol).
        if (_tab.value != shell.currentIndex) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _tab.value = shell.currentIndex,
          );
        }
        return _CatalogShell(shell: shell, onTab: _selectTab);
      },
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) =>
                  const MusicModeSurface(surface: MusicSurface.home),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/search',
              builder: (context, state) =>
                  const MusicModeSurface(surface: MusicSurface.search),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/library',
              builder: (context, state) =>
                  const MusicModeSurface(surface: MusicSurface.songs),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/history',
      builder: (context, state) =>
          _mini(const MusicModeSurface(surface: MusicSurface.history)),
    ),
    GoRoute(
      path: '/music/playlist/:id',
      builder: (context, state) => _mini(
        MusicModeSurface(
          surface: MusicSurface.playlist,
          playlistId: state.pathParameters['id'],
          seed: state.extra is PageSeed ? state.extra as PageSeed : null,
        ),
      ),
    ),
    GoRoute(
      path: '/music/album/:id',
      builder: (context, state) => _mini(
        MusicModeSurface(
          surface: MusicSurface.album,
          playlistId: state.pathParameters['id'],
        ),
      ),
    ),
    GoRoute(
      path: '/music/liked',
      builder: (context, state) =>
          _mini(const MusicModeSurface(surface: MusicSurface.liked)),
    ),
    GoRoute(
      path: '/music/repeat',
      builder: (context, state) =>
          _mini(const MusicModeSurface(surface: MusicSurface.onRepeat)),
    ),
    GoRoute(
      path: '/music/mood',
      builder: (context, state) => _mini(
        state.extra is MoodSeed
            ? MoodScreen(seed: state.extra as MoodSeed)
            : const MusicModeSurface(surface: MusicSurface.search),
      ),
    ),
    GoRoute(
      path: '/music/artists',
      builder: (context, state) =>
          _mini(const MusicModeSurface(surface: MusicSurface.artists)),
    ),
    GoRoute(
      path: '/music/artist/:id',
      builder: (context, state) => _mini(
        MusicModeSurface(
          surface: MusicSurface.artist,
          playlistId: state.pathParameters['id'],
        ),
      ),
    ),
    GoRoute(
      path: '/artist/:id',
      builder: (context, state) => _mini(
        ArtistScreen(
          id: state.pathParameters['id']!,
          seed: state.extra is PageSeed ? state.extra as PageSeed : null,
        ),
      ),
    ),
    GoRoute(
      path: '/artist/:id/more/:kind',
      builder: (context, state) {
        // «Ver todo» de un bloque de la página de artista.
        final kind = ArtistMoreKind.values
            .where((k) => k.name == state.pathParameters['kind'])
            .firstOrNull;
        return _mini(
          kind == null
              ? const MusicModeSurface(surface: MusicSurface.search)
              : ArtistMoreScreen(
                  id: state.pathParameters['id']!,
                  kind: kind,
                  name: state.extra is PageSeed
                      ? (state.extra as PageSeed).title
                      : null,
                ),
        );
      },
    ),
    GoRoute(
      path: '/album/:id',
      builder: (context, state) => _mini(
        AlbumScreen(
          id: state.pathParameters['id']!,
          seed: state.extra is PageSeed ? state.extra as PageSeed : null,
        ),
      ),
    ),
    // Sección ASMR: la página del canal (el reproductor de vídeo va a
    // pantalla completa, fuera del marco).
    GoRoute(
      path: '/asmr',
      builder: (context, state) => _mini(const AsmrScreen()),
    ),
    GoRoute(
      path: '/settings',
      builder: (context, state) => const SettingsScreen(),
    ),
    GoRoute(
      path: '/downloads',
      builder: (context, state) => _mini(const DownloadsScreen()),
    ),
    GoRoute(
      path: '/downloads/collection/:id',
      builder: (context, state) =>
          _mini(DownloadedCollectionScreen(id: state.pathParameters['id']!)),
    ),
    GoRoute(
      path: '/account',
      builder: (context, state) => ValueListenableBuilder(
        valueListenable: _profile,
        builder: (context, profile, _) => AccountScreen(profile: profile),
      ),
    ),
  ];

  @override
  void dispose() {
    _router.dispose();
    _profile.dispose();
    _tab.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // Crea ya el ajuste «solo descargadas» (main() ya restauró su valor).
    ref.read(offlineOnlyProvider);
    unawaited(_checkConnection());
  }

  /// Sin internet al arrancar y con canciones descargadas, la app deja al
  /// usuario en Biblioteca → Descargas, donde lo descargado se ve y suena sin
  /// internet ni datos. No cambia ningún ajuste ni bloquea la red: el usuario
  /// sigue libre de ir a cualquier otra parte, y el modo «Solo canciones
  /// descargadas» es solo suyo. No retrasa el primer fotograma, y solo mueve al
  /// usuario si sigue en Inicio.
  Future<void> _checkConnection() async {
    await DownloadStore.instance.load();
    if (!mounted ||
        OfflineMode.instance.manual ||
        !DownloadStore.instance.hasDownloads) {
      return;
    }
    if (await OfflineMode.hasInternet() || !mounted) return;
    final here = _router.routeInformationProvider.value.uri.path;
    if (here != '/') return;
    libraryTabRequests.value = LibraryTab.downloads;
    _router.go('/library');
  }

  @override
  Widget build(BuildContext context) => AdaptiveTheme(
    player: ref.watch(trackPlaybackControllerProvider),
    enabled: ref.watch(adaptCoverColorProvider),
    child: EffectsScope(
      reduced: ref.watch(reduceEffectsProvider),
      child: MusicModeHost(
        controller: ref.watch(musicModeControllerProvider(widget.profile.uid)),
        child: Router.withConfig(config: _router),
      ),
    ),
  );
}

/// Las páginas que se abren por encima de las pestañas (álbum, playlist,
/// artista, género, Recientes, Descargas…) ya no llevan su propio mini
/// reproductor: está en el marco fijo de abajo, común a todas.
Widget _mini(Widget child) => child;

/// Las pestañas. Con «solo descargadas» (o sin internet al arrancar) se
/// sustituyen por la lista de descargas, porque necesitan red.
class _CatalogShell extends StatelessWidget {
  const _CatalogShell({required this.shell, required this.onTab});

  final StatefulNavigationShell shell;
  final void Function(int index) onTab;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: OfflineMode.instance,
    builder: (context, _) => OfflineMode.instance.active
        ? const OfflineHome()
        : TabSwipe(
            index: shell.currentIndex,
            count: _CatalogNavigatorState._tabPaths.length,
            onTab: onTab,
            child: shell,
          ),
  );
}

/// Deslizar de lado sobre una pestaña lleva a la de al lado: hacia la
/// izquierda, la siguiente; hacia la derecha, la anterior (en los extremos no
/// pasa nada). Sobre un carrusel u otra cosa que se desliza de lado manda ella:
/// Flutter da el gesto al que está más adentro, así que solo cuenta un
/// deslizamiento por una zona sin bloque horizontal. Tiene que ser claro: un
/// buen tramo o un gesto rápido, no un roce.
class TabSwipe extends StatefulWidget {
  const TabSwipe({
    super.key,
    required this.index,
    required this.count,
    required this.onTab,
    required this.child,
  });

  final int index;
  final int count;
  final void Function(int index) onTab;
  final Widget child;

  /// Cuánto hay que arrastrar (fracción del ancho) o a qué velocidad (px/s).
  static const distance = .22;
  static const speed = 700.0;

  @override
  State<TabSwipe> createState() => _TabSwipeState();
}

class _TabSwipeState extends State<TabSwipe> {
  double _dx = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onHorizontalDragStart: (_) => _dx = 0,
    onHorizontalDragUpdate: (details) => _dx += details.delta.dx,
    onHorizontalDragEnd: (details) {
      final width = context.size?.width ?? 1;
      final velocity = details.primaryVelocity ?? 0;
      final far = _dx.abs() >= width * TabSwipe.distance;
      final fast = velocity.abs() >= TabSwipe.speed;
      // La dirección la marca el gesto entero; un tirón final en contra de lo
      // arrastrado no cuenta.
      final direction = far ? _dx.sign : (fast ? velocity.sign : 0.0);
      if (direction == 0 || (fast && !far && _dx.sign != velocity.sign)) {
        return;
      }
      final target = widget.index - direction.toInt();
      if (target < 0 || target >= widget.count) return;
      widget.onTab(target);
    },
    child: widget.child,
  );
}

/// El marco de la app, como el de Limusic: las páginas arriba y, debajo, una
/// sola barra fija con el vídeo de ASMR minimizado, el mini reproductor y las
/// pestañas. Al navegar solo cambian las páginas; la barra no se rehace ni se
/// desliza con ellas, y sigue a la vista en todas (álbum, artista, Ajustes…).
/// Se esconde con el teclado abierto, como antes.
class _PlayerFrame extends ConsumerWidget {
  const _PlayerFrame({
    required this.tab,
    required this.onTab,
    required this.child,
  });

  final ValueListenable<int> tab;
  final void Function(int index) onTab;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(trackPlaybackControllerProvider);
    LikedTracks? likes;
    try {
      likes = ref.watch(likedTracksProvider);
    } on Object {
      likes = null;
    }
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      body: child,
      bottomNavigationBar: ListenableBuilder(
        listenable: OfflineMode.instance,
        builder: (context, _) {
          // Sin conexión no hay pestañas: solo la lista de descargas.
          final tabs = !OfflineMode.instance.active;
          final bars = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Aviso de versión nueva: abre su modal; aquí no ocupa sitio.
              // Siempre montado, también con el teclado abierto.
              const UpdateBanner(),
              if (!keyboardOpen) ...[
                // El vídeo de ASMR minimizado, sobre el mini reproductor.
                const AsmrMiniBar(),
                MiniPlayer(
                  controller: controller,
                  likes: likes,
                  open: () => context.push('/player'),
                ),
                if (tabs) ...[
                  const Divider(height: 1),
                  ValueListenableBuilder<int>(
                    valueListenable: tab,
                    builder: (context, index, _) =>
                        _TabBar(index: index, onTab: onTab),
                  ),
                ],
              ],
            ],
          );
          // La barra de pestañas ya respeta la zona de gestos del sistema;
          // sin ella, el mini reproductor no debe quedar debajo.
          return tabs || keyboardOpen
              ? bars
              : SafeArea(top: false, child: bars);
        },
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({required this.index, required this.onTab});

  final int index;
  final void Function(int index) onTab;

  @override
  Widget build(BuildContext context) => NavigationBar(
    selectedIndex: index,
    labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    onDestinationSelected: onTab,
    destinations: const [
      NavigationDestination(
        icon: Icon(Icons.home_outlined),
        selectedIcon: Icon(Icons.home),
        label: 'Inicio',
      ),
      NavigationDestination(icon: Icon(Icons.search), label: 'Buscar'),
      NavigationDestination(
        icon: Icon(Icons.library_music_outlined),
        selectedIcon: Icon(Icons.library_music),
        label: 'Biblioteca',
      ),
    ],
  );
}
