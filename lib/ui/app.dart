import 'package:material_ui/material_ui.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../app_controller.dart';
import '../core/backup_status.dart';
import 'help_page.dart';
import 'not_backed_up_page.dart';
import 'settings_page.dart';
import 'thumbnail_cache.dart';
import 'timeline_view.dart';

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

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller, required this.media});

  final AppController controller;
  final MediaStoreClient media;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late ThumbnailCache _cache;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cache = _newCache();
    widget.controller.start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.controller.resume();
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
              title: 'Back up your photos',
              body:
                  'Stillferry reads your photos and videos to copy them to your own Immich server. '
                  'Allow their location too, so the copies keep it.',
              button: 'Allow access',
              onPressed: c.requestPermission,
            );
          case Gate.denied:
            return PermissionPage(
              title: 'Access is off',
              body: 'Turn on Photos and videos for Stillferry in the phone settings.',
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
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (box.maxHeight - 64).clamp(0, double.infinity),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Icon(Icons.photo_library_outlined, size: 56),
                  const SizedBox(height: 24),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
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
        ),
      ),
    );
  }
}

/// The card above the grid: where the backup stands and the one thing to do about it.
class StatusCard extends StatelessWidget {
  const StatusCard({
    super.key,
    required this.status,
    required this.onAction,
    required this.onShowList,
  });

  final BackupStatus status;
  final void Function(StatusAction action) onAction;
  final VoidCallback onShowList;

  static const Map<StatusAction, String> labels = <StatusAction, String>{
    StatusAction.connect: 'Connect',
    StatusAction.settings: 'Enter key',
    StatusAction.backUp: 'Back up now',
    StatusAction.stop: 'Stop',
    StatusAction.resume: 'Resume',
    StatusAction.retry: 'Check again',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = labels[status.action];
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (status.safe)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, top: 2),
                      child: Icon(
                        Icons.verified_outlined,
                        color: theme.colorScheme.primary,
                        semanticLabel: 'All safe',
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          status.headline,
                          key: const ValueKey<String>('status-headline'),
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          status.detail,
                          key: const ValueKey<String>('status-line'),
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (status.busy)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(),
              ),
            if (label != null || status.showList)
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: <Widget>[
                  if (status.showList)
                    TextButton(
                      key: const ValueKey<String>('list-button'),
                      onPressed: onShowList,
                      child: const Text('See which'),
                    ),
                  if (label != null)
                    FilledButton.tonal(
                      key: const ValueKey<String>('action-button'),
                      onPressed: () => onAction(status.action),
                      child: Text(label),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class NoticeBar extends StatelessWidget {
  const NoticeBar({super.key, required this.text, required this.onFix});

  final String text;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: colors.onTertiaryContainer),
              ),
            ),
            TextButton(onPressed: onFix, child: const Text('Fix')),
          ],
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

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final c = controller;
    void settings() => _open(context, SettingsPage(controller: c));
    void act(StatusAction action) {
      switch (action) {
        case StatusAction.connect:
        case StatusAction.settings:
          settings();
        case StatusAction.backUp:
          c.backUpNow();
        case StatusAction.stop:
          c.stopBackup();
        case StatusAction.resume:
          c.setPaused(false);
        case StatusAction.retry:
          c.refreshAll();
        case StatusAction.none:
          break;
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Stillferry'),
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('help-button'),
            tooltip: 'Help',
            icon: const Icon(Icons.help_outline),
            onPressed: () => _open(context, const HelpPage()),
          ),
          IconButton(
            key: const ValueKey<String>('settings-button'),
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: settings,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, box) => Column(
            children: <Widget>[
              // At a large font on a short screen the card scrolls instead of pushing the grid away.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight * 0.6),
                child: SingleChildScrollView(
                  child: Column(
                    children: <Widget>[
                      StatusCard(
                        status: c.status,
                        onAction: act,
                        onShowList: () => _open(
                          context,
                          NotBackedUpPage(controller: c, cache: cache),
                        ),
                      ),
                      if (c.limited)
                        NoticeBar(
                          text: 'Only the items you picked are backed up.',
                          onFix: c.openSettings,
                        )
                      else if (c.locationHidden)
                        NoticeBar(
                          text: 'Copies will lose their location.',
                          onFix: c.openSettings,
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: c.groups.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: Text(
                            'No photos or videos yet. Take one and it shows up here.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : TimelineView(groups: c.groups, cache: cache),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
