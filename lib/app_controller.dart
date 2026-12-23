import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:stillferry_media/stillferry_media.dart';
import 'package:workmanager/workmanager.dart';

import 'background/background.dart';
import 'background/upload_job.dart';
import 'config.dart';
import 'core/backup_status.dart';
import 'core/day_grouping.dart';
import 'core/models.dart';
import 'core/since.dart';
import 'core/upload_engine.dart';
import 'data/app_db.dart';
import 'data/immich_http.dart';
import 'data/server_url.dart';
import 'data/settings.dart';
import 'data/sync_service.dart';
import 'ui/scrubber.dart' show monthDayLabel;

/// What the home screen shows.
enum Gate { loading, askPermission, denied, ready }

class LibraryCounts {
  const LibraryCounts({
    this.device = 0,
    this.both = 0,
    this.remoteOnly = 0,
    this.failed = 0,
    this.hashed = 0,
    this.leftOut = 0,
  });

  /// Older than the start date and not on the server; [device] does not count them.
  final int leftOut;

  final int device;
  final int both;
  final int remoteOnly;
  final int failed;
  final int hashed;
}

/// One device file the server does not have, with the reason.
class PendingFile {
  const PendingFile(this.item, this.reason);

  final TimelineItem item;
  final String reason;
}

/// The result of pressing Connect.
class ConnectOutcome {
  const ConnectOutcome({this.ok = false, this.error, this.certificate});

  final bool ok;
  final String? error;

  /// SHA-256 of a certificate the phone does not trust, for the person to compare and accept.
  final String? certificate;
}

/// Holds what the screens show and runs the foreground side of syncing: scan, hash in an isolate,
/// ask the server. Uploading is handed to the backlog run and to WorkManager.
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

  /// Only the photos the person picked are visible (Android 14).
  bool limited = false;

  /// Android hides GPS positions, so copies on the server would lose them.
  bool locationHidden = false;
  List<DayGroup> groups = const <DayGroup>[];
  LibraryCounts counts = const LibraryCounts();
  ServerConfig? server;
  String? savedUrl;
  String? checking;

  /// Files are being read and compared (the scroll test waits for this to end).
  bool get hashing => checking != null;
  bool unreachable = false;
  bool verified = false;
  bool wifiOnly = true;
  bool paused = false;
  bool authFailed = false;
  BacklogState backlog = BacklogState.idle;
  ImmichHttpApi? api;

  Timer? _poll;
  bool _busy = false;
  bool _disposed = false;

  BackupStatus get status => statusFor(
    BackupFacts(
      files: counts.device,
      onServer: counts.both,
      failed: counts.failed,
      connected: server != null,
      keyRefused: authFailed,
      running: backlog == BacklogState.running,
      waiting: backlog == BacklogState.waiting,
      paused: paused,
      wifiOnly: wifiOnly,
      checking: checking,
      unreachable: unreachable,
      verified: verified,
      since: sinceLabel,
      leftOut: counts.leftOut,
    ),
  );

  /// Only files taken on or after this day are backed up; null backs up everything.
  DateTime? since;

  String? get sinceLabel => since == null ? null : monthDayLabel(since!);

  Future<void> start() async {
    wifiOnly = await settings.flag(SettingKeys.wifiOnly, fallback: true);
    paused = await settings.flag(SettingKeys.paused);
    since = await settings.since();
    server = await settings.server();
    savedUrl = await settings.serverUrl();
    _rebuildApi();
    await _applyPermission(await media.permissionStatus());
  }

  /// Back on screen: the person may have changed a permission in the phone settings, or taken photos.
  Future<void> resume() async {
    if (gate == Gate.loading) return;
    final p = await media.permissionStatus();
    final usable = p == MediaPermission.granted || p == MediaPermission.limited;
    if (usable && gate == Gate.ready) {
      limited = p == MediaPermission.limited;
      locationHidden = !await media.hasMediaLocation();
      await refreshAll();
    } else {
      await _applyPermission(p);
    }
  }

  Future<void> requestPermission() async =>
      _applyPermission(await media.requestPermission());

  Future<void> openSettings() => media.openAppSettings();

  /// The Fix button on the notice. Asking again shows Android's own chooser for picked items, and
  /// grants the location right without a dialog where photos are already allowed. The settings page
  /// has no switch for location, so it is only the fallback when asking changed nothing.
  Future<void> fixAccess() async {
    final wasLimited = limited;
    await requestPermission();
    if (!wasLimited && locationHidden) await openSettings();
  }

  Future<void> _applyPermission(MediaPermission p) async {
    switch (p) {
      case MediaPermission.granted:
      case MediaPermission.limited:
        limited = p == MediaPermission.limited;
        locationHidden = !await media.hasMediaLocation();
        gate = Gate.ready;
        _notify();
        await _reload(force: true);
        _poll ??= Timer.periodic(
          const Duration(seconds: 1),
          (_) => unawaited(refreshTimeline()),
        );
        await refreshAll();
      case MediaPermission.denied:
        gate = Gate.askPermission;
        _notify();
      case MediaPermission.permanentlyDenied:
        gate = Gate.denied;
        _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _rebuildApi() {
    api?.close();
    final s = server;
    api = s == null ? null : apiFor(s);
  }

  /// Scan the device, show it at once, hash what is new in isolates, then ask the server.
  Future<void> refreshAll() async {
    if (_busy) return;
    _busy = true;
    try {
      checking = 'Reading your photos and videos.';
      _notify();
      await sync.scan();
      await _reload(force: true);
      await sync.hashPending(
        onProgress: (done, total) {
          checking = '$done of $total read.';
          _notify();
        },
      );
      final a = api;
      if (a != null) {
        try {
          checking = 'Asking your server what it has.';
          _notify();
          await sync.refreshRemote(a);
          unreachable = false;
          verified = true;
        } on ApiException catch (e) {
          if (e.kind == ApiFailure.auth) {
            await settings.setFlag(SettingKeys.authFailed, true);
          } else {
            unreachable = true;
          }
        }
      }
      await _reload(force: true);
    } finally {
      checking = null;
      _busy = false;
      _notify();
    }
  }

  String _signature = '';

  Future<void> refreshTimeline() => _reload(force: false);

  Future<void> _reload({required bool force}) async {
    final state = await media.backlogState();
    final queue = await db.queueCounts();
    final remote = await db.remoteAssets();
    final local = await db.localAssets();
    authFailed = await settings.flag(SettingKeys.authFailed);
    final sig =
        '$since|${local.length}|${remote.length}|$queue|${local.where((a) => a.checksum != null).length}|$authFailed|$state';
    if (!force && sig == _signature) return;
    // A run that just ended may have crossed a refresh of ours, so ask the server again.
    final ended = backlog == BacklogState.running && state == BacklogState.idle;
    backlog = state;
    if (ended) {
      verified = false;
      unawaited(Future<void>.microtask(refreshAll));
    }
    _signature = sig;
    final merged = mergeTimeline(local, remote);
    groups = groupByDay(merged);
    final cutoff = cutoffMsOf(since);
    var failed = queue[UploadStatus.failed] ?? 0;
    if (cutoff > 0 && failed > 0) {
      failed = (await SqliteUploadStore(db).items())
          .where((i) => i.status == UploadStatus.failed && i.takenMs >= cutoff)
          .length;
    }
    // The numbers speak of the chosen range only; what is older and missing is counted apart.
    counts = LibraryCounts(
      device: local.where((a) => a.takenMs >= cutoff).length,
      both: merged
          .where((i) => i.state == SyncState.both && i.takenMs >= cutoff)
          .length,
      leftOut: countLeftOut(local, {
        for (final r in remote) r.checksum,
      }, cutoff),
      remoteOnly: merged.where((i) => i.state == SyncState.remoteOnly).length,
      failed: failed,
      hashed: local.where((a) => a.checksum != null).length,
    );
    _notify();
  }

  /// Device files the server does not have, newest first.
  Future<List<PendingFile>> notBackedUp() async {
    // A row speaks only for the bytes it was made for: a file read again (edited, or the location
    // right given) has a new checksum and has not been sent yet.
    final rows = {
      for (final i in await SqliteUploadStore(db).items())
        (i.localId, i.checksum): i,
    };
    final trashed = await db.trashed();
    return <PendingFile>[
      for (final g in groups)
        for (final item in g.items)
          if (item.state == SyncState.localOnly)
            PendingFile(
              item,
              reasonFor(
                hashed: item.checksum != null,
                trashed: trashed.contains(item.checksum),
                queueStatus: rows[(item.localId, item.checksum)]?.status.name,
                lastError: rows[(item.localId, item.checksum)]?.lastError,
                leftOutBefore: item.takenMs < cutoffMsOf(since)
                    ? sinceLabel
                    : null,
              ),
            ),
    ];
  }

  /// Checks the address and key against the server, saves them, and starts the first backup.
  Future<ConnectOutcome> connect(
    String typed,
    String key, {
    bool allowUnencrypted = false,
    String? certificate,
  }) async {
    final address = ServerUrl.parse(typed);
    if (address.problem != null) {
      return ConnectOutcome(error: address.problem);
    }
    if (address.unencrypted && !allowUnencrypted) {
      return const ConnectOutcome(
        error: 'Tick the box above to use http on your home network',
      );
    }
    if (key.trim().isEmpty) {
      return const ConnectOutcome(error: 'Enter your key');
    }
    final config = ServerConfig(
      url: address.url,
      apiKey: key.trim(),
      certificateSha256: certificate,
    );
    final probe = apiFor(config);
    try {
      await probe.serverVersion();
      // Ask for the other two rights now, so a key that cannot back up is refused here.
      await probe.probeUpload();
      await probe.probeSearch();
    } on ApiException catch (e) {
      if (e.kind == ApiFailure.certificate && certificate == null) {
        final print = await _certificateOf(Uri.parse(address.url));
        if (print != null) return ConnectOutcome(certificate: print);
      }
      return ConnectOutcome(error: connectMessage(e));
    } finally {
      probe.close();
    }
    await stopBackup();
    await settings.saveServer(config);
    server = config;
    savedUrl = config.url;
    _rebuildApi();
    authFailed = false;
    unreachable = false;
    verified = false;
    await _reload(force: true);
    await backUpNow();
    unawaited(refreshAll());
    return const ConnectOutcome(ok: true);
  }

  static String connectMessage(ApiException e) => switch (e.kind) {
    ApiFailure.auth =>
      e.status == 403
          ? 'That key is missing a permission listed below'
          : 'The server refused that key',
    ApiFailure.notImmich => 'No Immich server at that address',
    ApiFailure.certificate => 'The certificate is not the one you accepted',
    ApiFailure.timeout => 'The server did not answer in time',
    ApiFailure.network => 'No answer from that address',
    ApiFailure.server => 'The server had a problem, try again',
    ApiFailure.rejected => 'No Immich server at that address',
  };

  static Future<String?> _certificateOf(Uri url) async {
    String? print;
    try {
      final socket = await SecureSocket.connect(
        url.host,
        url.port,
        timeout: const Duration(seconds: 10),
        onBadCertificate: (cert) {
          print = ImmichHttpApi.fingerprint(cert.der);
          return false;
        },
      );
      socket.destroy();
    } on Object {
      // Expected: the handshake is refused after the certificate was seen.
    }
    return print;
  }

  /// Starts the run that keeps going with the app closed, and the periodic check for new photos.
  Future<void> backUpNow() async {
    if (server == null) return;
    if (paused) await _setPausedFlag(false);
    await media.requestNotifications();
    await retryFailed();
    final started = await media.startBacklog(wifiOnly: wifiOnly);
    // Android refused the long run: the short background job still gets through some of it.
    if (!started) await enqueueSyncNow(wifiOnly: wifiOnly);
    await schedulePeriodicSync(wifiOnly: wifiOnly);
    await _reload(force: true);
  }

  Future<void> retryFailed() => engineFor(
    db,
    api ?? apiFor(server!),
    settings,
    () => DateTime.now().millisecondsSinceEpoch,
  ).retryFailed();

  Future<void> stopBackup() async {
    await media.stopBacklog();
    await _reload(force: true);
  }

  Future<void> setWifiOnly(bool value) async {
    wifiOnly = value;
    await settings.setFlag(SettingKeys.wifiOnly, value);
    _notify();
    if (server == null) return;
    await schedulePeriodicSync(wifiOnly: value);
    if (backlog != BacklogState.idle) {
      // The network the run may use is fixed when it is started.
      await media.stopBacklog();
      await media.startBacklog(wifiOnly: value);
    }
  }

  /// Back up everything (null) or only what was taken on or after [day].
  Future<void> setSince(DateTime? day) async {
    await settings.setSince(day);
    since = await settings.since();
    await _reload(force: true);
    if (server != null && backlog != BacklogState.idle) {
      // The queue is made when a run starts, so it is started again to take in the new range.
      await media.stopBacklog();
      await media.startBacklog(wifiOnly: wifiOnly);
      await _reload(force: true);
    }
  }

  Future<void> _setPausedFlag(bool value) async {
    paused = value;
    await settings.setFlag(SettingKeys.paused, value);
    _notify();
  }

  Future<void> setPaused(bool value) async {
    await _setPausedFlag(value);
    if (value) {
      await stopBackup();
    } else {
      await backUpNow();
    }
  }

  Future<void> signOut() async {
    await media.stopBacklog();
    await Workmanager().cancelAll();
    await settings.signOut();
    server = null;
    _rebuildApi();
    verified = false;
    unreachable = false;
    await _reload(force: true);
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    api?.close();
    super.dispose();
  }
}
