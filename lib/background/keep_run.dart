/// Bringing the kept albums up to date, from the long run or the periodic job.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../config.dart';
import '../core/keep_engine.dart';
import '../core/upload_engine.dart';
import '../data/app_db.dart';
import '../data/immich_http.dart';
import '../data/keep_io.dart';
import '../data/keep_store.dart';
import '../data/settings.dart';
import '../data/sync_service.dart';
import 'upload_job.dart';

/// Downloads stop while paused, after the notification's Stop, on a metered network with "Wi-Fi only"
/// (the long run on Android 10 to 13 has no network condition of its own), and off the charger when
/// asked to.
class KeepGate implements RunGate {
  KeepGate(this.settings, this.media);

  final AppSettings settings;
  final MediaStoreClient media;

  Future<Hold> hold() async {
    if (await settings.flag(SettingKeys.keepPaused)) return Hold.paused;
    if (await media.stopPressed()) return Hold.stopped;
    if (await settings.flag(SettingKeys.wifiOnly, fallback: true) &&
        await media.isMetered()) {
      return Hold.wifi;
    }
    final url = await settings.serverUrl();
    if (url != null && !await keyMayTravel(settings, media, url)) {
      return Hold.network;
    }
    if (await settings.flag(SettingKeys.chargingOnly) &&
        !await media.isCharging()) {
      return Hold.charger;
    }
    return Hold.none;
  }

  @override
  Future<bool> allowed() async => await hold() == Hold.none;
}

Future<Directory> partsDirectory() async => Directory(
  p.join((await getApplicationSupportDirectory()).path, 'downloads'),
);

Future<KeepEngine> keepEngineFor(
  AppDb db,
  MediaStoreClient media,
  ImmichHttpApi api,
  AppSettings settings, {
  void Function(KeptFile file, int done, int total, int received)? onProgress,
}) async => KeepEngine(
  store: SqliteKeepStore(db),
  remote: ImmichKeepRemote(api, await partsDirectory()),
  device: MediaKeepDevice(media, db),
  nowMs: () => DateTime.now().millisecondsSinceEpoch,
  gate: KeepGate(settings, media),
  onProgress: onProgress,
  cap: settings.storageCap,
);

/// Null when nothing is kept or another keep run holds the lock.
///
/// Looks at the phone, asks the server, then downloads. With [deadlineMs] null it stays for retries
/// that are due within five minutes; anything later is the periodic job's.
Future<KeepReport?> runKeep(
  AppDb db,
  MediaStoreClient media,
  AppSettings settings,
  ImmichHttpApi api, {
  required String owner,
  int? deadlineMs,
  void Function(KeptFile file, int done, int total, int received)? onProgress,
}) async {
  if ((await SqliteKeepStore(db).albums()).isEmpty) return null;
  return withRunLock(media, 'keep:$owner', () async {
    final engine = await keepEngineFor(
      db,
      media,
      api,
      settings,
      onProgress: onProgress,
    );
    // With photo access the phone's own photos are known, and are not downloaded again.
    final permission = await media.permissionStatus();
    if (permission == MediaPermission.granted ||
        permission == MediaPermission.limited) {
      final sync = SyncService(db: db, media: media);
      await sync.scan();
      await sync.hashPending();
    }
    await engine.check();
    // What the phone holds was looked at; the server waits for a network the key may go over.
    if (!await keyMayTravel(settings, media, api.baseUrl)) {
      return KeepReport()..block = KeepBlock.gate;
    }
    try {
      await engine.sync();
    } on ApiException catch (e) {
      if (e.kind != ApiFailure.auth) rethrow;
      await db.putSetting(SettingKeys.authFailed, '1');
      return KeepReport()..block = KeepBlock.auth;
    }
    while (true) {
      final report = await engine.download(deadlineMs: deadlineMs);
      final due = report.nextDueMs;
      if (deadlineMs != null || report.block != KeepBlock.none) return report;
      if (due == null) return report;
      final wait = due - DateTime.now().millisecondsSinceEpoch;
      if (wait > const Duration(minutes: 5).inMilliseconds) return report;
      await Future<void>.delayed(
        Duration(milliseconds: wait.clamp(1000, 300000)),
      );
    }
  });
}
