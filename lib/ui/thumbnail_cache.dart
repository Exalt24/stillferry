import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:stillferry_media/stillferry_media.dart';

import '../config.dart';
import '../core/models.dart';
import '../data/immich_http.dart';

/// Where thumbnail bytes come from.
abstract class ThumbnailSource {
  Future<Uint8List> load(TimelineItem item, int px);
}

/// Device photos through MediaStore, server-only photos over HTTP with the API key.
class DeviceAndServerThumbnails implements ThumbnailSource {
  DeviceAndServerThumbnails({required this.media, this.apiOf, this.client});

  final MediaStoreClient media;

  /// Looked up on every load, because the user can sign in after the cache was built.
  final ImmichHttpApi? Function()? apiOf;

  /// For tests; otherwise the server's own client is used, which knows an accepted certificate.
  final http.Client? client;

  @override
  Future<Uint8List> load(TimelineItem item, int px) async {
    final id = item.localId;
    if (id != null) return media.thumbnail(id, px);
    final remote = item.remoteId;
    final server = apiOf?.call();
    if (remote == null || server == null) {
      throw StateError('no source for ${item.key}');
    }
    final url = server.thumbnailUrl(remote);
    final r =
        await (client?.get(url, headers: server.headers) ?? server.get(url));
    if (r.statusCode != 200) throw StateError('thumbnail ${r.statusCode}');
    return r.bodyBytes;
  }
}

/// How a cache behaves. The two presets are the measured before and after of docs/test-runs.
class CacheOptions {
  const CacheOptions({
    required this.maxBytes,
    required this.maxConcurrent,
    required this.requestPx,
    required this.cancelQueued,
    required this.newestFirst,
    required this.decodeAtTileSize,
  });

  /// First implementation: keep every thumbnail ever fetched, ask for 512 px whatever the tile
  /// size, decode it whole, and load in scroll order even for tiles that are already gone.
  static const CacheOptions naive = CacheOptions(
    maxBytes: 1 << 40,
    maxConcurrent: 8,
    requestPx: 512,
    cancelQueued: false,
    newestFirst: false,
    decodeAtTileSize: false,
  );

  /// Fixed: a byte-bounded least recently used cache, a request sized to the tile, queued requests
  /// of tiles that scrolled away dropped, and the tile that appeared last loaded first.
  static const CacheOptions bounded = CacheOptions(
    maxBytes: 24 * 1024 * 1024,
    maxConcurrent: 4,
    requestPx: 0,
    cancelQueued: true,
    newestFirst: true,
    decodeAtTileSize: true,
  );

  static CacheOptions fromBuild() => BuildConfig.naiveCache ? naive : bounded;

  final int maxBytes;
  final int maxConcurrent;

  /// Fixed request size in pixels, or 0 to use the tile's own size.
  final int requestPx;
  final bool cancelQueued;
  final bool newestFirst;
  final bool decodeAtTileSize;
}

/// A pending thumbnail request that a tile can give up on.
class ThumbnailTicket {
  ThumbnailTicket._(this.future, this._cancel);

  final Future<Uint8List?> future;
  final void Function() _cancel;

  void cancel() => _cancel();
}

class _Job {
  _Job(this.key, this.item, this.px);

  final String key;
  final TimelineItem item;
  final int px;
  final List<Completer<Uint8List?>> waiters = <Completer<Uint8List?>>[];
  bool cancelled = false;
}

/// Byte-bounded LRU of thumbnail bytes with a small request queue in front of the platform channel.
class ThumbnailCache {
  ThumbnailCache({required this.source, required this.options});

  final ThumbnailSource source;
  final CacheOptions options;

  final LinkedHashMap<String, Uint8List> _bytes =
      LinkedHashMap<String, Uint8List>();
  final Map<String, _Job> _jobs = <String, _Job>{};
  final List<_Job> _queue = <_Job>[];
  int _running = 0;
  int _held = 0;
  int peakHeldBytes = 0;
  int loads = 0;

  int get heldBytes => _held;

  int get entries => _bytes.length;

  /// Pixels to ask for a tile that is `tilePx` wide on screen.
  int pxFor(int tilePx) => options.requestPx == 0 ? tilePx : options.requestPx;

  Uint8List? peek(TimelineItem item, int tilePx) {
    final key = '${item.key}@${pxFor(tilePx)}';
    final hit = _bytes.remove(key);
    if (hit != null) _bytes[key] = hit;
    return hit;
  }

  ThumbnailTicket request(TimelineItem item, int tilePx) {
    final px = pxFor(tilePx);
    final key = '${item.key}@$px';
    final cached = _bytes.remove(key);
    if (cached != null) {
      _bytes[key] = cached;
      return ThumbnailTicket._(Future<Uint8List?>.value(cached), () {});
    }
    final job = _jobs.putIfAbsent(key, () {
      final j = _Job(key, item, px);
      _queue.add(j);
      return j;
    });
    final completer = Completer<Uint8List?>();
    job.waiters.add(completer);
    _pump();
    return ThumbnailTicket._(completer.future, () {
      if (!options.cancelQueued || completer.isCompleted) return;
      job.waiters.remove(completer);
      completer.complete(null);
      if (job.waiters.isEmpty && _queue.remove(job)) {
        _jobs.remove(job.key);
      }
    });
  }

  void _pump() {
    while (_running < options.maxConcurrent && _queue.isNotEmpty) {
      final job = options.newestFirst
          ? _queue.removeLast()
          : _queue.removeAt(0);
      _running++;
      unawaited(_run(job));
    }
  }

  Future<void> _run(_Job job) async {
    Uint8List? data;
    try {
      data = await source.load(job.item, job.px);
      loads++;
      _store(job.key, data);
    } on Object {
      data = null;
    } finally {
      _running--;
      _jobs.remove(job.key);
    }
    for (final w in job.waiters) {
      if (!w.isCompleted) w.complete(data);
    }
    _pump();
  }

  void _store(String key, Uint8List data) {
    _bytes[key] = data;
    _held += data.length;
    while (_held > options.maxBytes && _bytes.length > 1) {
      final oldest = _bytes.keys.first;
      _held -= _bytes.remove(oldest)!.length;
    }
    if (_held > peakHeldBytes) peakHeldBytes = _held;
  }

  void clear() {
    _bytes.clear();
    _held = 0;
  }
}
