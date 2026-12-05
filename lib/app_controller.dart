import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:stillferry_media/stillferry_media.dart';

import 'background/background.dart';
import 'config.dart';
import 'core/day_grouping.dart';
import 'core/models.dart';
import 'core/upload_engine.dart';
import 'data/app_db.dart';
import 'data/immich_http.dart';
import 'data/settings.dart';
import 'data/sync_service.dart';

/// What the home screen shows.
enum Gate { loading, askPermission, denied, blocked, ready }

class LibraryCounts {
  const LibraryCounts({
    this.device = 0,
    this.localOnly = 0,
    this.both = 0,
    this.remoteOnly = 0,
    this.waiting = 0,
    this.retrying = 0,
    this.failed = 0,
    this.hashed = 0,
  });

  final int device;
  final int localOnly;
  final int both;
  final int remoteOnly;
  final int waiting;
  final int retrying;
  final int failed;
  final int hashed;

  @override
  bool operator ==(Object other) =>
      other is LibraryCounts &&
      other.device == device &&
      other.localOnly == localOnly &&
      other.both == both &&
      other.remoteOnly == remoteOnly &&
      other.waiting == waiting &&
      other.retrying == retrying &&
      other.failed == failed &&
      other.hashed == hashed;

  @override
  int get hashCode => Object.hash(
    device,
    localOnly,
    both,
    remoteOnly,
    waiting,
    retrying,
    failed,
    hashed,
  );
}

/// Holds what the screens show and runs the foreground side of syncing: scan, hash in an isolate,
/// list the server. Uploading is handed to WorkManager.
class AppController extends ChangeNotifier {
  AppController({required this.db, required this.media})
    : settings = AppSettings(db),
      sync = SyncService(
        db: db,
        media: media,
        scanPageSize: BuildConfig.mediaOnMainThread ? 100000 : 400,
      );

  final AppDb db;
  final MediaStoreClient media;
  final AppSettings settings;
  final SyncService sync;

  Gate gate = Gate.loading;
  List<DayGroup> groups = const <DayGroup>[];
  LibraryCounts counts = const LibraryCounts();
  ServerConfig? server;
  String status = '';
  String? connectError;
  bool wifiOnly = true;
  bool paused = false;
  bool authFailed = false;
  bool hashing = false;
  ImmichHttpApi? api;

  Timer? _poll;
  bool _busy = false;

  Future<void> start() async {
    wifiOnly = await settings.flag(SettingKeys.wifiOnly, fallback: true);
    paused = await settings.flag(SettingKeys.paused);
    server = await settings.server();
    _rebuildApi();
    await _applyPermission(await media.permissionStatus());
  }

  Future<void> requestPermission() async =>
      _applyPermission(await media.requestPermission());

  Future<void> openSettings() => media.openAppSettings();

  Future<void> _applyPermission(MediaPermission p) async {
    switch (p) {
      case MediaPermission.granted:
        gate = Gate.ready;
        notifyListeners();
        await refreshAll();
        _poll ??= Timer.periodic(
          const Duration(seconds: 1),
          (_) => unawaited(refreshTimeline()),
        );
      case MediaPermission.denied:
        gate = Gate.askPermission;
        notifyListeners();
      case MediaPermission.permanentlyDenied:
        gate = Gate.denied;
        notifyListeners();
    }
  }

  void _rebuildApi() {
    final s = server;
    api = s == null ? null : ImmichHttpApi(baseUrl: s.url, apiKey: s.apiKey);
  }

  /// Scan the device, show it at once, hash what is new in isolates, then ask the server.
  Future<void> refreshAll() async {
    if (_busy) return;
    _busy = true;
    try {
      status = 'Reading photos';
      notifyListeners();
      await sync.scan();
      await _reload(force: true);
      hashing = true;
      status = 'Checking photos';
      notifyListeners();
      await sync.hashPending(
        onProgress: (done, total) {
          status = 'Checking photos $done of $total';
          notifyListeners();
        },
      );
      hashing = false;
      final a = api;
      if (a != null) {
        try {
          status = 'Asking the server';
          notifyListeners();
          await sync.refreshRemote(a);
        } on ApiException catch (e) {
          status = 'Server not reachable';
          if (e.kind == ApiFailure.auth) {
            authFailed = true;
          }
        }
      }
      await _reload(force: true);
      if (status != 'Server not reachable') {
        status = '';
      }
    } finally {
      hashing = false;
      _busy = false;
      notifyListeners();
    }
  }

  String _signature = '';

  Future<void> refreshTimeline() => _reload(force: false);

  Future<void> _reload({required bool force}) async {
    final queue = await db.queueCounts();
    final remote = await db.remoteAssets();
    final local = await db.localAssets();
    authFailed = await settings.flag(SettingKeys.authFailed);
    final sig =
        '${local.length}|${remote.length}|${queue.toString()}|${local.where((a) => a.checksum != null).length}|$authFailed';
    if (!force && sig == _signature) return;
    _signature = sig;
    final merged = mergeTimeline(local, remote);
    groups = groupByDay(merged);
    counts = LibraryCounts(
      device: local.length,
      localOnly: merged.where((i) => i.state == SyncState.localOnly).length,
      both: merged.where((i) => i.state == SyncState.both).length,
      remoteOnly: merged.where((i) => i.state == SyncState.remoteOnly).length,
      waiting:
          (queue[UploadStatus.pending] ?? 0) +
          (queue[UploadStatus.inFlight] ?? 0),
      retrying: queue[UploadStatus.retryWait] ?? 0,
      failed: queue[UploadStatus.failed] ?? 0,
      hashed: local.where((a) => a.checksum != null).length,
    );
    notifyListeners();
  }

  /// Checks the address and key against the server, saves them, and starts a first upload run.
  Future<bool> connect(String url, String key) async {
    connectError = null;
    notifyListeners();
    final probe = ImmichHttpApi(baseUrl: url.trim(), apiKey: key.trim());
    try {
      final version = await probe.serverVersion();
      server = ServerConfig(url: url.trim(), apiKey: key.trim());
      await settings.saveServer(server!);
      _rebuildApi();
      status = 'Connected to Immich $version';
      authFailed = false;
      notifyListeners();
      await syncNow();
      unawaited(refreshAll());
      return true;
    } on ApiException catch (e) {
      connectError = e.kind == ApiFailure.auth
          ? 'The key was refused'
          : 'No answer from that address';
      notifyListeners();
      return false;
    }
  }

  Future<void> syncNow() async {
    await enqueueSyncNow(wifiOnly: wifiOnly);
    await schedulePeriodicSync(wifiOnly: wifiOnly);
    status = 'Upload queued';
    notifyListeners();
  }

  Future<void> setWifiOnly(bool value) async {
    wifiOnly = value;
    await settings.setFlag(SettingKeys.wifiOnly, value);
    if (server != null) await schedulePeriodicSync(wifiOnly: value);
    notifyListeners();
  }

  Future<void> setPaused(bool value) async {
    paused = value;
    await settings.setFlag(SettingKeys.paused, value);
    if (!value && server != null) await syncNow();
    notifyListeners();
  }

  Future<void> signOut() async {
    await settings.signOut();
    server = null;
    api = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}
