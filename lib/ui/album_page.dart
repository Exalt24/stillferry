import 'package:material_ui/material_ui.dart';

import '../core/albums.dart';
import '../core/sizes.dart';
import '../core/upload_engine.dart';
import '../keep_controller.dart';
import 'albums_page.dart';
import 'thumb.dart';
import 'thumbnail_cache.dart';

/// Asks before files leave the phone. True when the person said yes.
Future<bool> confirmStopKeeping(BuildContext context, KeptView view) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Stop keeping this album?'),
      content: Text(
        view.frees == 0
            ? 'No files are removed from this phone.'
            : '${formatBytes(view.frees)} is freed on this phone. The album stays on your server.',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey<String>('remove-confirm'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Stop keeping'),
        ),
      ],
    ),
  );
  return yes ?? false;
}

/// One album: what it holds, what keeping it takes, and the switch.
class AlbumPage extends StatefulWidget {
  const AlbumPage({
    super.key,
    required this.keep,
    required this.cache,
    required this.album,
  });

  final KeepController keep;
  final ThumbnailCache cache;
  final Album album;

  @override
  State<AlbumPage> createState() => _AlbumPageState();
}

class _AlbumPageState extends State<AlbumPage> {
  AlbumDetail? _detail;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final detail = await widget.keep.detail(widget.album);
      if (mounted) setState(() => _detail = detail);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = KeepController.albumMessage(e));
    }
  }

  Future<void> _switch(bool value) async {
    final keep = widget.keep;
    final messenger = ScaffoldMessenger.of(context);
    if (!value) {
      final view = keep.viewOf(widget.album.id);
      if (view == null || !await confirmStopKeeping(context, view)) return;
    }
    setState(() => _busy = true);
    String? problem;
    if (value) {
      problem = await keep.keep(widget.album, _detail!);
    } else {
      final released = await keep.remove(widget.album.id);
      if (released.left > 0) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '${itemCount(released.left)} left on this phone because it changed.',
            ),
          ),
        );
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.album.name)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.keep,
          builder: (context, _) {
            final detail = _detail;
            final error = _error;
            final view = widget.keep.viewOf(widget.album.id);
            if (error != null && view == null) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(error),
                    TextButton(
                      onPressed: _load,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              );
            }
            if (detail == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final String state;
            if (view != null) {
              state =
                  '${view.onPhone} of ${view.total} on this phone, ${formatBytes(view.bytes)}';
            } else if (detail.fits) {
              state =
                  'Adds ${formatBytes(detail.add)}. ${formatBytes(detail.free)} is free.';
            } else {
              state =
                  'Needs ${formatBytes(detail.need)}, only ${formatBytes(detail.free)} is free.';
            }
            return CustomScrollView(
              slivers: <Widget>[
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      SwitchListTile(
                        key: const ValueKey<String>('keep-switch'),
                        title: const Text('Keep on this phone'),
                        subtitle: Text(
                          '${itemCount(detail.assets.length)}, ${formatBytes(detail.size)}\n$state',
                        ),
                        isThreeLine: true,
                        value: view != null,
                        onChanged: _busy || (view == null && !detail.fits)
                            ? null
                            : _switch,
                      ),
                      if (view != null && view.waiting > 0)
                        const LinearProgressIndicator(),
                      if (widget.album.shared)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: Text(
                            'This album is shared. Backing up its folder in another app can copy these into your library.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
                if (detail.assets.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'This album is empty.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 130,
                    mainAxisSpacing: 2,
                    crossAxisSpacing: 2,
                  ),
                  itemCount: detail.assets.length,
                  itemBuilder: (context, i) {
                    final a = detail.assets[i];
                    return Semantics(
                      label: a.name,
                      image: true,
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          AssetThumb(
                            key: ValueKey<String>(a.id),
                            item: serverPicture(a.id),
                            cache: widget.cache,
                            px: 256,
                          ),
                          if (a.video)
                            const Align(
                              alignment: Alignment.topRight,
                              child: Icon(
                                Icons.play_circle_fill,
                                color: Colors.white,
                                semanticLabel: 'Video',
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
