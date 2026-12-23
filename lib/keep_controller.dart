import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:stillferry_media/stillferry_media.dart';

import 'app_controller.dart';
import 'background/background.dart';
import 'background/keep_run.dart';
import 'config.dart';
import 'core/albums.dart';
import 'core/keep_engine.dart';
import 'core/sizes.dart';
import 'core/upload_engine.dart';
import 'data/keep_store.dart';

/// One kept album as the screens show it.
class KeptView {
  const KeptView({
    required this.album,
    this.total = 0,
    this.onPhone = 0,
    this.waiting = 0,
    this.failed = 0,
    this.lost = 0,
    this.bytes = 0,
    this.frees = 0,
  });

  final KeptAlbum album;
  final int total;
  final int onPhone;
  final int waiting;
  final int failed;

  /// Removed from the phone by somebody else.
  final int lost;

  /// What this album's files take on the phone.
  final int bytes;

  /// What stopping to keep it would free: files no other kept album needs.
  final int frees;
}

/// Works out what each kept album holds. Pure, so the numbers on screen are tested.
List<KeptView> keptViews(
  List<KeptAlbum> albums,
  Map<String, List<AlbumAsset>> members,
  List<KeptFile> files,
) {
  final rows = <String, KeptFile>{for (final f in files) f.checksum: f};
  final users = <String, int>{};
  for (final album in albums) {
    for (final c in {
      for (final a in members[album.id] ?? const <AlbumAsset>[]) a.checksum,
    }) {
      users[c] = (users[c] ?? 0) + 1;
    }
  }
  return [
    for (final album in albums)
      () {
        var onPhone = 0, waiting = 0, failed = 0, lost = 0;
        var bytes = 0, frees = 0;
        final wanted = {
          for (final a in members[album.id] ?? const <AlbumAsset>[]) a.checksum,
        };
        for (final c in wanted) {
          final f = rows[c];
          switch (f?.state) {
            case KeptState.done:
              onPhone++;
              bytes += f!.size;
              if (users[c] == 1) frees += f.size;
            case KeptState.elsewhere:
            case KeptState.changed:
              onPhone++;
            case KeptState.failed:
              failed++;
            case KeptState.lost:
              lost++;
            case KeptState.waiting:
            case KeptState.retry:
            case null:
              waiting++;
          }
        }
        return KeptView(
          album: album,
          total: wanted.length,
          onPhone: onPhone,
          waiting: waiting,
          failed: failed,
          lost: lost,
          bytes: bytes,
          frees: frees,
        );
      }(),
  ];
}

/// What one album holds and what keeping it would take.
class AlbumDetail {
  const AlbumDetail({
    required this.assets,
    required this.size,
    required this.add,
    required this.need,
    required this.free,
  });

  final List<AlbumAsset> assets;
  final int size;
  final int add;
  final int need;
  final int free;

  bool get fits => need <= free;
}

/// The albums on the server and the ones kept on the phone. Downloading is done by the long run and
/// the periodic job; this only changes what is asked for and shows where it stands.
class KeepController extends ChangeNotifier {
  KeepController(this.app) : store = SqliteKeepStore(app.db);

  final AppController app;
  final SqliteKeepStore store;

  MediaStoreClient get media => app.media;

  /// Null until the server has answered once.
  List<Album>? albums;
  String? albumsError;
  bool loadingAlbums = false;

  List<KeptView> kept = const <KeptView>[];
  int bytes = 0;
  BacklogState running = BacklogState.idle;
  bool paused = false;
  bool stopped = false;
  bool chargingOnly = false;
  bool charging = true;
  bool keyRefused = false;

  Timer? _poll;
  bool _reloading = false;
  bool _disposed = false;
  String? _server;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<KeepEngine> _engine() =>
      keepEngineFor(app.db, media, app.api!, app.settings);

  Future<void> start() async {
    _poll ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(reload()),
    );
    await reload();
    await loadAlbums();
  }

  /// Back on screen: look at what is still on the phone and ask the server again.
  Future<void> resume() async {
    if (app.server == null) return;
    if (kept.isNotEmpty) {
      final engine = await _engine();
      await engine.check();
      await reload();
      await _run();
    }
    await loadAlbums();
  }

  Future<void> loadAlbums() async {
    final api = app.api;
    if (api == null || loadingAlbums) return;
    if (_server != app.server?.url) albums = null;
    _server = app.server?.url;
    loadingAlbums = true;
    albumsError = null;
    _notify();
    try {
      albums = await api.albums();
    } on ApiException catch (e) {
      albumsError = albumMessage(e);
    } finally {
      loadingAlbums = false;
      _notify();
    }
  }

  static String albumMessage(ApiException e) => switch (e.kind) {
    ApiFailure.auth =>
      e.status == 403
          ? 'This key is missing album.read or asset.download'
          : 'The server refused your key',
    ApiFailure.network || ApiFailure.timeout => 'Your server is not reachable',
    ApiFailure.certificate => 'The certificate is not the one you accepted',
    ApiFailure.rejected => 'This album is no longer on your server',
    ApiFailure.server => 'The server had a problem, try again',
    ApiFailure.notImmich => 'No Immich server at that address',
  };

  Future<void> reload() async {
    if (_reloading) return;
    _reloading = true;
    try {
      final rows = await store.albums();
      final members = <String, List<AlbumAsset>>{
        for (final a in rows) a.id: await store.members(a.id),
      };
      final files = await store.files();
      final views = keptViews(rows, members, files);
      final total = files
          .where((f) => f.state == KeptState.done)
          .fold<int>(0, (sum, f) => sum + f.size);
      final state = await media.backlogState();
      final pausedNow = await app.settings.flag(SettingKeys.keepPaused);
      final stoppedNow = await media.stopPressed();
      final chargingNow = await app.settings.flag(SettingKeys.chargingOnly);
      final plugged = !chargingNow || await media.isCharging();
      final refused = await app.settings.flag(SettingKeys.authFailed);
      final signature = [
        for (final v in views)
          '${v.album.id} ${v.album.name} ${v.total} ${v.onPhone} ${v.waiting} ${v.failed} '
              '${v.lost} ${v.bytes} ${v.frees} ${v.album.held.length} ${v.album.problem.name}',
        total,
        state,
        pausedNow,
        stoppedNow,
        chargingNow,
        plugged,
        refused,
      ].join('|');
      if (signature == _signature) return;
      _signature = signature;
      kept = views;
      bytes = total;
      running = state;
      paused = pausedNow;
      stopped = stoppedNow;
      chargingOnly = chargingNow;
      charging = plugged;
      keyRefused = refused;
      _notify();
    } finally {
      _reloading = false;
    }
  }

  String _signature = '';

  KeptView? viewOf(String albumId) =>
      kept.where((v) => v.album.id == albumId).firstOrNull;

  /// The files of [album] and whether they fit. Throws [ApiException].
  Future<AlbumDetail> detail(Album album) async {
    final assets = await app.api!.albumAssets(album.id);
    final cost = await (await _engine()).cost(assets);
    return AlbumDetail(
      assets: assets,
      size: assets.fold<int>(0, (sum, a) => sum + a.size),
      add: cost.add,
      need: cost.need,
      free: cost.free,
    );
  }

  Future<void> _run() async {
    await media.startBacklog(wifiOnly: app.wifiOnly);
    await enqueueResume(wifiOnly: app.wifiOnly);
    await app.schedule();
    await reload();
  }

  /// Returns why the album cannot be kept, or null once it is.
  Future<String?> keep(Album album, AlbumDetail detail) async {
    final engine = await _engine();
    final cost = await engine.cost(detail.assets);
    if (cost.need > cost.free) {
      return 'Not enough space: this needs ${formatBytes(cost.need)}, '
          '${formatBytes(cost.free)} is free';
    }
    await engine.keep(album, detail.assets);
    await media.clearStopPressed();
    await media.requestNotifications();
    await _run();
    return null;
  }

  Future<Released> remove(String albumId) async {
    final released = await (await _engine()).remove(albumId);
    await app.schedule();
    await reload();
    return released;
  }

  Future<void> approveRemoval(String albumId) async {
    final held = viewOf(albumId)?.album.held;
    if (held == null) return;
    await (await _engine()).approveRemoval(albumId, held);
    await reload();
  }

  Future<void> keepRemoved(String albumId) async {
    final held = viewOf(albumId)?.album.held;
    if (held == null) return;
    await (await _engine()).keepRemoved(albumId, held);
    await reload();
  }

  Future<void> downloadAgain() async {
    await (await _engine()).fetchAgain();
    await resumeDownloads();
  }

  /// "Check now", and "Resume" after a pause or the notification's Stop.
  Future<void> resumeDownloads() async {
    await app.settings.setFlag(SettingKeys.keepPaused, false);
    await app.settings.setFlag(SettingKeys.authFailed, false);
    await media.clearStopPressed();
    await _run();
  }

  Future<void> setPaused(bool value) async {
    await app.settings.setFlag(SettingKeys.keepPaused, value);
    if (value) {
      await reload();
    } else {
      await resumeDownloads();
    }
  }

  Future<void> setChargingOnly(bool value) async {
    await app.settings.setFlag(SettingKeys.chargingOnly, value);
    await reload();
    if (kept.isNotEmpty) await _run();
  }

  /// Signed out: nothing kept any more, the files stay.
  void forget() {
    albums = null;
    albumsError = null;
    kept = const <KeptView>[];
    bytes = 0;
    _signature = '';
    _server = null;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    super.dispose();
  }
}
