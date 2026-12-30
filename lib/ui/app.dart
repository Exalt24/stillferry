import 'package:material_ui/material_ui.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../app_controller.dart';
import '../keep_controller.dart';
import 'albums_page.dart';
import 'connect_page.dart';
import 'kept_page.dart';
import 'notice.dart';
import 'settings_page.dart';
import 'thumbnail_cache.dart';

const Color _seed = Color(0xFF1F4E79);

ThemeData appTheme(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: _seed, brightness: brightness),
  useMaterial3: true,
);

class StillferryApp extends StatelessWidget {
  const StillferryApp({
    super.key,
    required this.controller,
    required this.media,
  });

  final AppController controller;
  final MediaStoreClient media;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Stillferry',
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: HomePage(controller: controller, media: media),
    );
  }
}

/// Connect on a new install; after that Albums, Kept and Settings.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller, required this.media});

  final AppController controller;
  final MediaStoreClient media;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final ThumbnailCache _cache;
  late final KeepController _keep = KeepController(widget.controller);
  bool _wasConnected = false;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cache = _newCache();
    widget.controller.addListener(_connectionChanged);
    widget.controller.start();
  }

  /// The albums are loaded once there is a server to ask.
  void _connectionChanged() {
    final connected = widget.controller.server != null;
    if (connected && !_wasConnected) {
      _tab = 0;
      _keep.start();
    }
    _wasConnected = connected;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_connectionChanged);
    _keep.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    widget.controller.resume();
    _keep.resume();
  }

  ThumbnailCache _newCache() {
    final options = CacheOptions.fromBuild();
    if (options.decodeAtTileSize) {
      // The decoded image cache is capped with the byte cache so both stay small.
      PaintingBinding.instance.imageCache
        ..maximumSizeBytes = 32 * 1024 * 1024
        ..maximumSize = 300;
    }
    return ThumbnailCache(
      source: DeviceAndServerThumbnails(
        media: widget.media,
        apiOf: () => widget.controller.api,
      ),
      options: options,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        if (!c.loaded) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (c.server == null) return ConnectPage(controller: c, first: true);
        return Scaffold(
          body: IndexedStack(
            index: _tab,
            children: <Widget>[
              AlbumsPage(keep: _keep, cache: _cache),
              KeptPage(keep: _keep, cache: _cache),
              SettingsPage(controller: c, keep: _keep, cache: _cache),
            ],
          ),
          bottomNavigationBar: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (c.awayFromHome)
                Notice(
                  text:
                      'Waiting for your home network. Your server uses http, which others on a '
                      'network can read, so your key is not sent from this one.',
                  action: 'This is my home network',
                  onAction: () async {
                    await c.trustThisNetwork();
                    await _keep.reload();
                  },
                  live: true,
                ),
              NavigationBar(
                selectedIndex: _tab,
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: const <Widget>[
                  NavigationDestination(
                    icon: Icon(Icons.photo_album_outlined),
                    selectedIcon: Icon(Icons.photo_album),
                    label: 'Albums',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.offline_pin_outlined),
                    selectedIcon: Icon(Icons.offline_pin),
                    label: 'Kept',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: 'Settings',
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
