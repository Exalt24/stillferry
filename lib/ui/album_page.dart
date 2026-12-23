import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/albums.dart';
import '../core/keep_engine.dart';
import '../core/sizes.dart';
import '../core/upload_engine.dart';
import '../keep_controller.dart';
import 'albums_page.dart';
import 'kept_page.dart';
import 'thumb.dart';
import 'thumbnail_cache.dart';
import 'viewer_page.dart';

/// A kept album or rule as an album, so it opens without asking the server.
Album albumOf(KeptView view) => Album(
  id: view.album.id,
  name: view.album.name,
  count: view.total,
  owned: view.album.owned,
  shared: view.album.shared,
);

void openAlbum(
  BuildContext context,
  KeepController keep,
  ThumbnailCache cache,
  Album album,
) => unawaited(
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => AlbumPage(keep: keep, cache: cache, album: album),
    ),
  ),
);

/// What stopping does to the files, and never a promise about the server that nothing has checked.
String stopKeepingText(KeptView view) {
  if (view.frees == 0) return 'No files are removed from this phone.';
  final freed = '${formatBytes(view.frees)} is freed on this phone.';
  final only = itemCount(view.onlyCopy);
  final album = view.album;
  if (view.onlyCopy > 0) {
    if (album.problem == AlbumProblem.gone) {
      return album.owned
          ? '$freed This album is no longer on your server, so the copies of $only here may be the only ones.'
          : '$freed This album is no longer shared with you, so the copies of $only here may be the only ones you can get.';
    }
    return isRule(album.id)
        ? '$freed $only no longer match this rule, and nothing has checked that your server still has them.'
        : '$freed $only left this album on your server, so the copies here may be the only ones.';
  }
  return switch (album.problem) {
    AlbumProblem.unreachable || AlbumProblem.incomplete =>
      '$freed Your server could not be checked just now, so make sure it still has them.',
    _ => '$freed Your server keeps them.',
  };
}

/// Asks before files leave the phone. True when the person said yes.
Future<bool> confirmStopKeeping(BuildContext context, KeptView view) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        isRule(view.album.id)
            ? 'Stop keeping these?'
            : 'Stop keeping this album?',
      ),
      content: Text(stopKeepingText(view)),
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

/// One album or rule: what it holds, what keeping it takes, and the switch. A kept one is shown from
/// what the phone knows, so it opens with no server.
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
  List<KeptItem>? _local;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.keep.addListener(_readLocal);
    _readLocal();
    _load();
  }

  @override
  void dispose() {
    widget.keep.removeListener(_readLocal);
    super.dispose();
  }

  Future<void> _readLocal() async {
    if (widget.keep.viewOf(widget.album.id) == null) {
      if (_local != null && mounted) setState(() => _local = null);
      return;
    }
    final items = await widget.keep.items(widget.album.id);
    if (mounted) setState(() => _local = items);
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

  String _state(KeptView? view, AlbumDetail? detail) {
    if (view != null) {
      return '${view.onPhone} of ${view.total} on this phone, ${formatBytes(view.bytes)}';
    }
    final d = detail!;
    if (!d.fits) {
      final also = d.waiting > 0
          ? ' with the ${formatBytes(d.waiting)} still waiting'
          : '';
      return 'Needs ${formatBytes(d.need)}$also, only ${formatBytes(d.free)} is free.';
    }
    final cap = widget.keep.cap;
    return cap != null && d.add > cap
        ? 'Your ${formatBytes(cap)} limit keeps the newest only.'
        : 'Adds ${formatBytes(d.add)}. ${formatBytes(d.free)} is free.';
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
            final items = view != null
                ? _local
                : detail == null
                ? null
                : [for (final a in detail.assets) KeptItem(a)];
            if (items == null) {
              if (error == null) {
                return const Center(child: CircularProgressIndicator());
              }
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
            final size = items.fold<int>(0, (sum, i) => sum + i.asset.size);
            return CustomScrollView(
              slivers: <Widget>[
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (error != null)
                        Material(
                          color: theme.colorScheme.tertiaryContainer,
                          child: ListTile(
                            title: Semantics(
                              liveRegion: true,
                              child: Text('$error.'),
                            ),
                            trailing: TextButton(
                              onPressed: _load,
                              child: const Text('Try again'),
                            ),
                          ),
                        ),
                      SwitchListTile(
                        key: const ValueKey<String>('keep-switch'),
                        title: const Text('Keep on this phone'),
                        subtitle: Text(
                          '${itemCount(items.length)}, ${formatBytes(size)}\n${_state(view, detail)}',
                        ),
                        isThreeLine: true,
                        value: view != null,
                        onChanged: _busy || (view == null && !detail!.fits)
                            ? null
                            : _switch,
                      ),
                      if (view != null && view.waiting > 0) ...<Widget>[
                        LinearProgressIndicator(
                          value: view.total == 0
                              ? 0
                              : view.onPhone / view.total,
                          semanticsLabel: 'Downloaded',
                        ),
                        KeptNotice(keep: widget.keep),
                      ],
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
                if (items.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        isRule(widget.album.id)
                            ? 'Nothing on your server matches this yet.'
                            : 'This album is empty.',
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
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final a = item.asset;
                    return Semantics(
                      label: a.name,
                      image: true,
                      button: true,
                      child: InkWell(
                        key: ValueKey<String>('cell-${a.name}'),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ViewerPage(
                              keep: widget.keep,
                              albumId: widget.album.id,
                              items: items,
                              start: i,
                            ),
                          ),
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            AssetThumb(
                              key: ValueKey<String>('${a.id}-${item.mediaId}'),
                              item: item.mediaId == null
                                  ? serverPicture(a.id)
                                  : devicePicture(item.mediaId!),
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
