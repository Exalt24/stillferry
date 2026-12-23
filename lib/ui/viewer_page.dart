import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../keep_controller.dart';

/// One photo or video at full size, swiped through in the album's order. What is on the phone needs
/// no server.
class ViewerPage extends StatefulWidget {
  const ViewerPage({
    super.key,
    required this.keep,
    required this.items,
    required this.start,
  });

  final KeepController keep;
  final List<KeptItem> items;
  final int start;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  late final PageController _pages = PageController(initialPage: widget.start);
  late int _at = widget.start;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          widget.items[_at].asset.name,
          style: const TextStyle(fontSize: 16),
        ),
      ),
      body: SafeArea(
        child: PageView.builder(
          controller: _pages,
          itemCount: widget.items.length,
          onPageChanged: (i) => setState(() => _at = i),
          itemBuilder: (context, i) {
            final item = widget.items[i];
            final id = item.mediaId;
            if (item.asset.video) {
              return id == null
                  ? const _Note('Keep this album to play its videos here.')
                  : _Video(key: ValueKey<int>(id), mediaId: id);
            }
            return _Photo(
              key: ValueKey<String>('${item.asset.id}-$id'),
              keep: widget.keep,
              item: item,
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
  const _Photo({super.key, required this.keep, required this.item});

  final KeepController keep;
  final KeptItem item;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  late final Future<Uint8List> _bytes = _load();

  Future<Uint8List> _load() async {
    final id = widget.item.mediaId;
    if (id != null) return widget.keep.media.photo(id, 2560);
    final api = widget.keep.app.api!;
    final r = await api
        .get(api.previewUrl(widget.item.asset.id))
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw StateError('preview ${r.statusCode}');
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
                ? 'Your server is not reachable, and this one is not on the phone.'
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
            VideoProgressIndicator(_video, allowScrubbing: true),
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
                  '${_clock(value.position)} of ${_clock(value.duration)}',
                  style: const TextStyle(color: Colors.white),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  static String _clock(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
}
