import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:stillferry_media/stillferry_media.dart';
import 'package:workmanager/workmanager.dart';

import 'background/background.dart';
import 'background/keep_run.dart';
import 'background/upload_job.dart';
import 'config.dart';
import 'core/backup_status.dart';
import 'core/day_grouping.dart';
import 'core/keep_engine.dart';
import 'core/library.dart';
import 'core/models.dart';
import 'core/since.dart';
import 'core/upload_engine.dart';
import 'data/app_db.dart';
import 'data/immich_http.dart';
import 'data/keep_store.dart';
import 'data/server_url.dart';
import 'data/settings.dart';
import 'data/sync_service.dart';
import 'ui/scrubber.dart' show monthDayLabel;

/// Everything that names the server or came from it leaves with a sign out: the saved values, the
/// file picker's album names and fetched files, and downloads not yet finished.
Future<void> forgetSignIn(
  AppSettings settings,
  MediaStoreClient media,
  Directory parts,
) async {
  await settings.signOut();
  await media.forgetAttached();
  if (await parts.exists()) await parts.delete(recursive: true);
  await media.rootsChanged();
}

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
  const ConnectOutcome({
    this.ok = false,
    this.error,
    this.certificate,
    this.otherLibrary = false,
    this.backupTurnedOff = false,
  });

  final bool ok;

  /// Another server or account: backup was on and is now off until the person turns it on.
  final bool backupTurnedOff;

  /// The albums kept now belong to another server or account: ask before forgetting the list.
  final bool otherLibrary;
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

  /// The settings have been read.
  bool loaded = false;

  /// "Back up this phone". Off on a new install.
  bool backupOn = false;

  /// Where the backup screen stands on photo access; meaningless while backup is off.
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

  /// "Wi-Fi only" is on and the network in use is metered.
  bool offWifi = false;

  /// A plain HTTP server on a network the person has not called theirs: nothing is sent.
  bool awayFromHome = false;
  bool sendable = false;
  bool paused = false;

  /// Stop was pressed, on the backup card or on the notification, and not resumed.
  bool stopped = false;

  /// The person has chosen once what to back up.
  bool rangeChosen = false;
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
      stopped: stopped,
      wifiOnly: wifiOnly,
      offWifi: offWifi,
      away: awayFromHome,
      sendable: sendable,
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
    rangeChosen = await settings.flag(SettingKeys.rangeChosen);
    server = await settings.server();
    savedUrl = await settings.serverUrl();
    backupOn = await settings.flag(SettingKeys.backupOn);
    authFailed = await settings.flag(SettingKeys.authFailed);
    _rebuildApi();
    await lookAtNetwork();
    loaded = true;
    _notify();
    if (backupOn) await _applyPermission(await media.permissionStatus());
  }

  /// Back on screen: the person may have changed a permission in the phone settings, or taken photos.
  Future<void> resume() async {
    if (!loaded) return;
    await lookAtNetwork();
    if (!backupOn || gate == Gate.loading) return;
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
          (_) => unawaited(_tick()),
        );
        await refreshAll();
        // Turned on, or allowed just now: the first run starts by itself.
        await _sendNew();
      case MediaPermission.denied:
        gate = Gate.askPermission;
        _notify();
      case MediaPermission.permanentlyDenied:
        gate = Gate.denied;
        _notify();
    }
  }

  /// Turns "Back up this phone" on or off. Returns why it could not be turned on.
  Future<String?> setBackupOn(bool value) async {
    if (value) {
      final a = api;
      if (a == null) return 'Connect your server first';
      try {
        final missing = missingPermissions(await a.permissions(), const [
          'asset.upload',
        ]);
        if (missing != null) return missing;
      } on ApiException catch (e) {
        return connectMessage(e);
      }
      backupOn = true;
      await settings.setFlag(SettingKeys.backupOn, true);
      await _liftStop();
      _notify();
      await requestPermission();
    } else {
      await _turnOff();
      await _setRangeChosen();
      await _haltRun();
      await schedule();
      _notify();
    }
    return null;
  }

  Future<void> _turnOff() async {
    backupOn = false;
    await settings.setFlag(SettingKeys.backupOn, false);
    _poll?.cancel();
    _poll = null;
  }

  Future<void> _setRangeChosen() async {
    rangeChosen = true;
    await settings.setFlag(SettingKeys.rangeChosen, true);
  }

  Future<void> _liftStop() async {
    stopped = false;
    await settings.setFlag(SettingKeys.backupStopped, false);
    await media.clearStopPressed(uploads: true);
  }

  /// Ends the long run for the uploads' sake; downloads that were going with it carry on.
  Future<void> _haltRun() async {
    await media.stopBacklog();
    await continueDownloads();
  }

  /// Starts the long run when a kept file is due and nothing holds downloads. A network or a charger
  /// that is missing is waited for by the queued job.
  Future<void> continueDownloads() async {
    if (server == null || authFailed) return;
    final due = (await SqliteKeepStore(db).files()).any(
      (f) => f.state == KeptState.waiting || f.state == KeptState.retry,
    );
    if (!due) return;
    final hold = await KeepGate(settings, media).hold();
    if (hold == Hold.paused || hold == Hold.stopped) return;
    if (hold == Hold.none) await media.startBacklog(wifiOnly: wifiOnly);
    await enqueueResume(wifiOnly: wifiOnly);
  }

  /// Whether a run would find anything to send, without counting what was given up on.
  Future<bool> _sendable() async {
    final from = cutoffMsOf(since);
    final known = <String>{
      for (final r in await db.remoteAssets()) r.checksum,
      ...await db.trashed(),
      for (final i in await SqliteUploadStore(db).items())
        if (i.status == UploadStatus.done || i.status == UploadStatus.failed)
          i.checksum,
    };
    return (await db.backupAssets()).any(
      (a) =>
          a.takenMs >= from &&
          a.checksum != null &&
          !known.contains(a.checksum),
    );
  }

  /// A run that starts by itself: only when there is something to send and nothing holds it.
  Future<void> _sendNew() async {
    if (server == null || !backupOn) return;
    await schedulePeriodicSync(wifiOnly: wifiOnly);
    if (authFailed || !await _sendable()) return;
    final hold = await PauseGate(settings, media).hold();
    if (hold == Hold.wifi) await enqueueSyncNow(wifiOnly: wifiOnly);
    if (hold == Hold.none) await _startRun();
  }

  /// The periodic job exists while there is something for it to do.
  Future<void> schedule() async {
    final busy =
        server != null &&
        (backupOn || (await SqliteKeepStore(db).albums()).isNotEmpty);
    if (busy) {
      await schedulePeriodicSync(wifiOnly: wifiOnly);
    } else {
      await Workmanager().cancelByUniqueName(periodicUniqueName);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _rebuildApi() {
    api?.close();
    final s = server;
    api = s == null ? null : apiFor(s, settings, media);
  }

  /// Whether the key may go out on the network in use, noted for the screen.
  Future<void> lookAtNetwork() async {
    final s = server;
    final away = s != null && !await keyMayTravel(settings, media, s.url);
    if (away == awayFromHome) return;
    awayFromHome = away;
    _notify();
    // Back home: what was waiting is asked for now.
    if (!away) unawaited(refreshAll());
  }

  /// The person says this network is theirs.
  Future<void> trustThisNetwork() async {
    final s = server;
    if (s == null) return;
    final here = await media.networkId(s.url);
    if (here == null) return;
    await settings.addHomeNetwork(here);
    await lookAtNetwork();
    await continueDownloads();
    await _sendNew();
  }

  /// Scan the device, show it at once, hash what is new in isolates, then ask the server.
  Future<void> refreshAll() async {
    if (_busy || !backupOn || gate != Gate.ready) return;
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

  bool _ticking = false;
  DateTime _quietUntil = DateTime(0);

  /// The once a second look. A reload that was slow is left to rest for a while, so a large library
  /// that is changing does not take the whole of a slow phone.
  Future<void> _tick() async {
    if (_ticking || DateTime.now().isBefore(_quietUntil)) return;
    _ticking = true;
    final watch = Stopwatch()..start();
    try {
      await refreshTimeline();
    } finally {
      _ticking = false;
      _quietUntil = DateTime.now().add(watch.elapsed * 4);
    }
  }

  Future<void> _reload({required bool force}) async {
    final state = await media.backlogState();
    // Read first: a change that lands while the rows are read is picked up by the next look.
    final revision = await db.revision('timeline');
    authFailed = await settings.flag(SettingKeys.authFailed);
    stopped =
        await settings.flag(SettingKeys.backupStopped) ||
        await media.stopPressed(uploads: true);
    offWifi = wifiOnly && await media.isMetered();
    await lookAtNetwork();
    final sig = '$offWifi|$since|$revision|$authFailed|$stopped|$state';
    if (!force && sig == _signature) return;
    sendable = offWifi && await _sendable();
    final queue = await db.queueCounts();
    final remote = await db.remoteAssets();
    final local = await db.backupAssets();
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
    if (failed > 0) {
      // Only files that are still on the phone, in the chosen range, are problems.
      final here = <String>{
        for (final a in local)
          if (a.takenMs >= cutoff) a.checksum ?? 'id ${a.id}',
      };
      failed = (await SqliteUploadStore(db).items())
          .where(
            (i) =>
                i.status == UploadStatus.failed &&
                (here.contains(i.checksum) || here.contains('id ${i.localId}')),
          )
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
    bool startOver = false,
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
    var keepKept = true;
    var otherAccount = false;
    var sameAccount = true;
    String? userId;
    try {
      await probe.serverVersion();
      // What the key may do is checked now, so a key that cannot do the job is refused here.
      final permissions = await probe.permissions();
      var missing = missingPermissions(permissions, keepPermissions);
      if (missing != null) return ConnectOutcome(error: missing);
      await probe.probeSearch();
      userId = await probe.userId();
      final kept = await SqliteKeepStore(db).albums();
      final oldUrl = await settings.serverUrl();
      final oldUserId = await settings.userId();
      final oldKey = await settings.apiKey();
      final changed =
          oldUrl != null && (oldUrl != config.url || oldKey != config.apiKey);
      final named = oldUserId != null && userId != null;
      // Without account ids, the same key or the kept albums listed again show it is the same one.
      sameAccount = named
          ? oldUserId == userId
          : !changed || oldKey == config.apiKey;
      if (!sameAccount && !named && kept.isNotEmpty) {
        sameAccount = sameLibrary(
          oldUserId: oldUserId,
          newUserId: userId,
          kept: kept,
          seen: await probe.albums(),
        );
      }
      // Backup was chosen for one library. It is not carried to another without being asked.
      otherAccount = !sameAccount;
      if (backupOn && !otherAccount) {
        missing = missingPermissions(permissions, const ['asset.upload']);
        if (missing != null) return ConnectOutcome(error: missing);
      }
      if (kept.isNotEmpty && changed && !sameAccount) {
        if (!startOver) return const ConnectOutcome(otherLibrary: true);
        keepKept = false;
      }
    } on ApiException catch (e) {
      if (e.kind == ApiFailure.certificate && certificate == null) {
        final print = await _certificateOf(Uri.parse(address.url));
        if (print != null) return ConnectOutcome(certificate: print);
      }
      return ConnectOutcome(error: connectMessage(e));
    } finally {
      probe.close();
    }
    await media.stopBacklog();
    await settings.saveServer(
      config,
      keepKept: keepKept,
      userId: userId,
      sameAccount: sameAccount,
    );
    // Connecting is the person saying the server is to be used from here.
    if (config.url.startsWith('http://')) {
      final here = await media.networkId(config.url);
      if (here != null) await settings.addHomeNetwork(here);
    }
    await media.rootsChanged();
    server = config;
    savedUrl = config.url;
    _rebuildApi();
    await lookAtNetwork();
    authFailed = false;
    unreachable = false;
    verified = false;
    final turnedOff = otherAccount && backupOn;
    if (turnedOff) await _turnOff();
    await schedule();
    await continueDownloads();
    if (backupOn && gate == Gate.ready) {
      await _reload(force: true);
      // Connecting does not lift a pause or a Stop.
      if (await PauseGate(settings, media).hold() == Hold.none) {
        await retryFailed();
        await _startRun();
      }
      unawaited(refreshAll());
    }
    _notify();
    return ConnectOutcome(ok: true, backupTurnedOff: turnedOff);
  }

  static const List<String> keepPermissions = <String>[
    'server.about',
    'album.read',
    'asset.read',
    'asset.view',
    'asset.download',
  ];

  /// Names what a key lacks, in Immich's own words. Null when it has all of [needed].
  static String? missingPermissions(Set<String> have, List<String> needed) {
    if (have.contains('all')) return null;
    final missing = [
      for (final p in needed)
        if (!have.contains(p)) p,
    ];
    return missing.isEmpty ? null : 'This key is missing ${missing.join(', ')}';
  }

  static String connectMessage(ApiException e) => switch (e.kind) {
    ApiFailure.auth =>
      e.status == 403
          ? 'That key is missing a permission'
          : 'The server refused that key',
    ApiFailure.notImmich =>
      (e.status ?? 0) >= 300 && (e.status ?? 0) < 400 && e.message.isNotEmpty
          ? 'That address redirects to ${e.message}. Enter that one instead.'
          : 'No Immich server at that address',
    ApiFailure.awayFromHome => 'Waiting for your home network',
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

  /// "Back up now" and "Resume": lifts a pause and a Stop, tries the given up files again and starts.
  Future<void> backUpNow() async {
    if (server == null || !backupOn) return;
    if (paused) await _setPausedFlag(false);
    await _liftStop();
    await retryFailed();
    await _startRun();
    // Android 10 to 13 ends the long run on mobile data, so it is queued for when Wi-Fi is there.
    if (await PauseGate(settings, media).hold() == Hold.wifi) {
      await enqueueSyncNow(wifiOnly: wifiOnly);
    }
  }

  /// Starts the run that keeps going with the app closed, and the periodic check for new photos.
  Future<void> _startRun() async {
    await media.requestNotifications();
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

  /// Stop on the backup card. It holds until Back up now or Resume, also against the periodic job.
  Future<void> stopBackup() async {
    await settings.setFlag(SettingKeys.backupStopped, true);
    await _haltRun();
    await _reload(force: true);
  }

  Future<void> setWifiOnly(bool value) async {
    wifiOnly = value;
    await settings.setFlag(SettingKeys.wifiOnly, value);
    _notify();
    if (server == null) return;
    await schedule();
    // Asked now: with backup off nothing has been keeping [backlog] up to date.
    if (await media.backlogState() != BacklogState.idle) {
      // The network the run may use is fixed when it is started.
      await media.stopBacklog();
      await media.startBacklog(wifiOnly: value);
    } else if (!value) {
      // What was waiting for Wi-Fi may go now.
      await continueDownloads();
      await _sendNew();
    }
    if (backupOn && gate == Gate.ready) await _reload(force: true);
  }

  /// Back up everything (null) or only what was taken on or after [day].
  Future<void> setSince(DateTime? day) async {
    await settings.setSince(day);
    since = await settings.since();
    await _setRangeChosen();
    await _reload(force: true);
    if (server != null &&
        backupOn &&
        await media.backlogState() != BacklogState.idle) {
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
      await _haltRun();
      await _reload(force: true);
    } else {
      await backUpNow();
    }
  }

  Future<void> signOut() async {
    await media.stopBacklog();
    await Workmanager().cancelAll();
    await _turnOff();
    stopped = false;
    await forgetSignIn(settings, media, await partsDirectory());
    savedUrl = null;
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
