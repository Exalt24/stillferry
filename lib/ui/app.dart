import 'package:material_ui/material_ui.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../app_controller.dart';
import 'help_page.dart';
import 'sign_in_page.dart';
import 'thumbnail_cache.dart';
import 'timeline_view.dart';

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
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2B6CB0)),
        useMaterial3: true,
      ),
      home: HomePage(controller: controller, media: media),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller, required this.media});

  final AppController controller;
  final MediaStoreClient media;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late ThumbnailCache _cache;

  @override
  void initState() {
    super.initState();
    _cache = _newCache();
    widget.controller.start();
  }

  ThumbnailCache _newCache() {
    final options = CacheOptions.fromBuild();
    if (!options.decodeAtTileSize) {
      return ThumbnailCache(source: _source(), options: options);
    }
    // The decoded image cache is capped with the byte cache so both stay small.
    PaintingBinding.instance.imageCache
      ..maximumSizeBytes = 32 * 1024 * 1024
      ..maximumSize = 300;
    return ThumbnailCache(source: _source(), options: options);
  }

  ThumbnailSource _source() => DeviceAndServerThumbnails(
    media: widget.media,
    apiOf: () => widget.controller.api,
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        switch (c.gate) {
          case Gate.loading:
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          case Gate.askPermission:
            return PermissionPage(
              title: 'Show your photos',
              body: 'Stillferry needs to read the photos on this phone to list them and back them up.',
              button: 'Allow photos',
              onPressed: c.requestPermission,
            );
          case Gate.denied:
          case Gate.blocked:
            return PermissionPage(
              title: 'Photos are off',
              body: 'Turn on Photos for Stillferry in the phone settings.',
              button: 'Open settings',
              onPressed: c.openSettings,
            );
          case Gate.ready:
            return TimelinePage(controller: c, cache: _cache);
        }
      },
    );
  }
}

class PermissionPage extends StatelessWidget {
  const PermissionPage({
    super.key,
    required this.title,
    required this.body,
    required this.button,
    required this.onPressed,
  });

  final String title;
  final String body;
  final String button;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(Icons.photo_library_outlined, size: 56),
              const SizedBox(height: 24),
              Text(title, style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 12),
              Text(body, style: Theme.of(context).textTheme.bodyLarge),
              const SizedBox(height: 32),
              FilledButton(
                key: const ValueKey<String>('permission-button'),
                onPressed: onPressed,
                child: Text(button),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TimelinePage extends StatelessWidget {
  const TimelinePage({
    super.key,
    required this.controller,
    required this.cache,
  });

  final AppController controller;
  final ThumbnailCache cache;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final n = c.counts;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stillferry'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('sync-button'),
            tooltip: 'Upload now',
            icon: const Icon(Icons.cloud_upload_outlined),
            onPressed: c.server == null ? null : c.syncNow,
          ),
          IconButton(
            key: const ValueKey<String>('help-button'),
            tooltip: 'Help',
            icon: const Icon(Icons.help_outline),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const HelpPage())),
          ),
          IconButton(
            key: const ValueKey<String>('settings-button'),
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SignInPage(controller: c),
              ),
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(34),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                key: const ValueKey<String>('status-line'),
                c.server == null
                    ? '${n.device} photos. Not connected.'
                    : '${n.device} on phone, ${n.both} on server, ${n.waiting} waiting'
                          '${n.retrying > 0 ? ', ${n.retrying} retrying' : ''}'
                          '${n.failed > 0 ? ', ${n.failed} failed' : ''}'
                          '${c.authFailed ? '. Key refused.' : ''}'
                          '${c.status.isEmpty ? '' : '. ${c.status}'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ),
      ),
      body: c.groups.isEmpty
          ? const Center(child: Text('No photos yet'))
          : TimelineView(groups: c.groups, cache: cache),
    );
  }
}
