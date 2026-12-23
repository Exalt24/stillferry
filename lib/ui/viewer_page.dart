import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/keep_engine.dart';
import '../keep_controller.dart';
import 'kept_page.dart';

/// Why a video that is not on the phone cannot be played here.
String videoReason(KeepController keep, String albumId, KeptItem item) {
  if (keep.viewOf(albumId) == null) {
    return 'Keep this album to play its videos here.';
  }
  const again = 'Use "Download again" on the Kept tab.';
  switch (item.state) {
    case KeptState.capped:
      return 'Left out by your storage limit. You can raise it in Settings.';
    case KeptState.lost:
      return 'This video was removed from this phone. $again';
    case KeptState.failed:
      return 'This video could not be downloaded. $again';
    case KeptState.elsewhere:
      return 'This phone already has this video. Open it in your gallery, or allow access to '
          'photos in Settings.';
    case KeptState.waiting:
    case KeptState.retry:
    case KeptState.done:
    case KeptState.changed:
    case null:
      final held = keptNotice(keep)?.text;
      final next = item.state == KeptState.retry
          ? 'The last try did not finish and it will be tried again.'
          : 'It is in the queue.';
      return 'Not downloaded yet. ${held ?? next}';
  }
}

/// The server answered for a preview, but not with one.
class PreviewRefused implements Exception {
  const PreviewRefused(this.status);

  final int status;
}

/// Why a photo that is not on the phone cannot be shown: only silence is the server being away.
String previewProblem(Object error) => switch (error) {
  PreviewRefused(status: 401 || 403) =>
    'The server refused your key, so this one cannot be shown.',
  PreviewRefused(:final status) =>
    'Your server sent no preview of this one (error $status), and it is not on the phone.',
  _ => 'Your server is not reachable, and this one is not on the phone.',
};

/// One photo or video at full size, swiped through in the album's order. What is on the phone needs
/// no server.
class ViewerPage extends StatefulWidget {
  const ViewerPage({
    super.key,
    required this.keep,
    required this.albumId,
    required this.items,
    required this.start,
  });

  final KeepController keep;
  final String albumId;
  final List<KeptItem> items;
  final int start;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  late final PageController _pages = PageController(initialPage: widget.start);
  late int _at = widget.start;
  late List<KeptItem> _items = widget.items;

  /// The photo on screen is zoomed in: a drag then moves it and does not turn the page.
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    widget.keep.addListener(_reread);
  }

  /// A download can finish, fail or be held while the page is open.
  Future<void> _reread() async {
    if (widget.keep.viewOf(widget.albumId) == null) {
      if (mounted) setState(() {});
      return;
    }
    final now = {
      for (final i in await widget.keep.items(widget.albumId)) i.asset.id: i,
    };
    if (!mounted) return;
    setState(() {
      final shown = _items[_at].mediaId;
      _items = [for (final i in widget.items) now[i.asset.id] ?? i];
      // A file that just arrived is drawn afresh, not zoomed.
      if (_items[_at].mediaId != shown) _zoomed = false;
    });
  }

  Future<void> _hand(Future<bool> Function() send) async {
    final messenger = ScaffoldMessenger.of(context);
    var sent = false;
    try {
      sent = await send();
    } on PlatformException {
      sent = false;
    }
    if (!sent) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No app on this phone could take it.')),
      );
    }
  }

  @override
  void dispose() {
    widget.keep.removeListener(_reread);
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = _items[_at];
    final onPhone = current.mediaId;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(current.asset.name, style: const TextStyle(fontSize: 16)),
        actions: <Widget>[
          if (onPhone != null) ...<Widget>[
            IconButton(
              key: const ValueKey<String>('share'),
              tooltip: 'Share',
              icon: const Icon(Icons.share),
              onPressed: () => _hand(
                () => widget.keep.media.share(onPhone, current.asset.mime),
              ),
            ),
            IconButton(
              key: const ValueKey<String>('open-with'),
              tooltip: 'Open with',
              icon: const Icon(Icons.open_in_new),
              onPressed: () => _hand(
                () => widget.keep.media.openWith(onPhone, current.asset.mime),
              ),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: PageView.builder(
          controller: _pages,
          itemCount: _items.length,
          physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
          onPageChanged: (i) => setState(() {
            _at = i;
            _zoomed = false;
          }),
          itemBuilder: (context, i) {
            final item = _items[i];
            final id = item.mediaId;
            if (item.asset.video) {
              return id == null
                  ? _Note(videoReason(widget.keep, widget.albumId, item))
                  : _Video(key: ValueKey<int>(id), mediaId: id);
            }
            return _Photo(
              key: ValueKey<String>('${item.asset.id}-$id'),
              keep: widget.keep,
              item: item,
              onZoom: (zoomed) {
                if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
              },
            );
          },
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white),
      ),
    ),
  );
}

class _Photo extends StatefulWidget {
  const _Photo({
    super.key,
    required this.keep,
    required this.item,
    required this.onZoom,
  });

  final KeepController keep;
  final KeptItem item;
  final void Function(bool zoomed) onZoom;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  late final Future<Uint8List> _bytes = _load();
  final TransformationController _view = TransformationController();

  @override
  void initState() {
    super.initState();
    _view.addListener(
      () => widget.onZoom(_view.value.getMaxScaleOnAxis() > 1.01),
    );
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  Future<Uint8List> _load() async {
    final id = widget.item.mediaId;
    if (id != null) return widget.keep.media.photo(id, 2560);
    final api = widget.keep.app.api!;
    final r = await api
        .get(api.previewUrl(widget.item.asset.id))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw PreviewRefused(r.statusCode);
    return r.bodyBytes;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null) {
          return InteractiveViewer(
            transformationController: _view,
            maxScale: 6,
            child: Image.memory(
              bytes,
              fit: BoxFit.contain,
              semanticLabel: widget.item.asset.name,
            ),
          );
        }
        if (snapshot.hasError) {
          return _Note(
            widget.item.mediaId == null
                ? previewProblem(snapshot.error!)
                : 'This file cannot be opened. It may have been removed.',
          );
        }
        return const Center(child: CircularProgressIndicator());
      },
    );
  }
}

class _Video extends StatefulWidget {
  const _Video({super.key, required this.mediaId});

  final int mediaId;

  @override
  State<_Video> createState() => _VideoState();
}

class _VideoState extends State<_Video> {
  late final VideoPlayerController _video = VideoPlayerController.contentUri(
    Uri.parse('content://media/external/video/media/${widget.mediaId}'),
  );
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await _video.initialize();
      if (!mounted) return;
      await _video.play();
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _video.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const _Note('This video cannot be played.');
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: _video,
      builder: (context, value, _) {
        if (!value.isInitialized) {
          return const Center(child: CircularProgressIndicator());
        }
        return Column(
          children: <Widget>[
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: value.aspectRatio,
                  child: VideoPlayer(_video),
                ),
              ),
            ),
            SeekBar(
              position: value.position,
              duration: value.duration,
              onSeek: _video.seekTo,
            ),
            Row(
              children: <Widget>[
                IconButton(
                  key: const ValueKey<String>('video-play'),
                  tooltip: value.isPlaying ? 'Pause' : 'Play',
                  color: Colors.white,
                  icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
                  onPressed: () =>
                      value.isPlaying ? _video.pause() : _video.play(),
                ),
                Text(
                  '${clock(value.position)} of ${clock(value.duration)}',
                  style: const TextStyle(color: Colors.white),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

String clock(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// Where the video is, to drag or to step through with a screen reader.
class SeekBar extends StatefulWidget {
  const SeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
  });

  final Duration position;
  final Duration duration;
  final Future<void> Function(Duration) onSeek;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  /// Where the thumb is while a finger holds it: the video catches up behind.
  double? _held;

  @override
  Widget build(BuildContext context) {
    final length = widget.duration.inMilliseconds.toDouble();
    final max = length <= 0 ? 1.0 : length;
    String at(double ms) => clock(Duration(milliseconds: ms.round()));
    return MergeSemantics(
      child: Semantics(
        label: 'Position in the video',
        child: SizedBox(
          height: 48,
          child: Slider(
            key: const ValueKey<String>('video-seek'),
            max: max,
            value: (_held ?? widget.position.inMilliseconds.toDouble()).clamp(
              0,
              max,
            ),
            activeColor: Colors.white,
            inactiveColor: Colors.white30,
            semanticFormatterCallback: (ms) => '${at(ms)} of ${at(max)}',
            onChanged: (ms) {
              setState(() => _held = ms);
              widget.onSeek(Duration(milliseconds: ms.round()));
            },
            onChangeEnd: (_) => setState(() => _held = null),
          ),
        ),
      ),
    );
  }
}
