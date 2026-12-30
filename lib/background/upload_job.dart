import 'dart:async';

import 'package:stillferry_media/stillferry_media.dart';

import '../config.dart';
import '../core/keep_engine.dart';
import '../core/models.dart';
import '../core/since.dart';
import '../core/upload_engine.dart';
import '../data/app_db.dart';
import '../data/immich_http.dart';
import '../data/keep_store.dart';
import '../data/settings.dart';
import '../data/sync_service.dart';
import 'keep_run.dart';

/// Uploads stop when backup is switched off, while paused, after Stop on the backup card or on the notification, and on a metered
/// network with "Wi-Fi only": the engine checks it before every batch and every photo.
class PauseGate implements RunGate {
  PauseGate(this._settings, [this._media]);

  final AppSettings _settings;
  final MediaStoreClient? _media;

  Future<Hold> hold() async {
    // Switched off while a background run was sending.
    if (!await _settings.flag(SettingKeys.backupOn)) return Hold.off;
    if (await _settings.flag(SettingKeys.paused)) return Hold.paused;
    if (await _settings.flag(SettingKeys.backupStopped)) return Hold.stopped;
    final media = _media;
    if (media == null) return Hold.none;
    if (await media.stopPressed(uploads: true)) return Hold.stopped;
    if (await _settings.flag(SettingKeys.wifiOnly, fallback: true) &&
        await media.isMetered()) {
      return Hold.wifi;
    }
    final url = await _settings.serverUrl();
    if (url != null && !await keyMayTravel(_settings, media, url)) {
      return Hold.network;
    }
    return Hold.none;
  }

  @override
  Future<bool> allowed() async => await hold() == Hold.none;
}

bool isVideoName(String name) => RegExp(
  r'\.(mp4|mov|m4v|3gp|webm|mkv|avi|ts|mts|m2ts|wmv)$',
  caseSensitive: false,
).hasMatch(name);

/// Always over https. Over http only on a network the person has called theirs, or through a VPN.
Future<bool> keyMayTravel(
  AppSettings settings,
  MediaStoreClient media,
  String url,
) async =>
    !url.startsWith('http://') ||
    await media.keyMayTravel(url, await settings.homeNetworks());

/// With [media] every call first asks whether the key may leave. Only the connect screen goes
/// without: there the person has just typed the address and pressed the button.
ImmichHttpApi apiFor(
  ServerConfig s, [
  AppSettings? settings,
  MediaStoreClient? media,
]) => ImmichHttpApi(
  baseUrl: s.url,
  apiKey: s.apiKey,
  certificateSha256: s.certificateSha256,
  permit: settings == null || media == null || !s.url.startsWith('http://')
      ? null
      : () => keyMayTravel(settings, media, s.url),
);

/// The queue engine wired to the database: what is sent is written down as being on the server.
UploadEngine engineFor(
  AppDb db,
  ImmichApi api,
  AppSettings settings,
  int Function() clock, {
  Future<void> Function(UploadItem item)? onSettled,
  void Function(UploadItem item, int sent, int total)? onProgress,
  MediaStoreClient? media,
}) => UploadEngine(
  store: SqliteUploadStore(db),
  api: api,
  nowMs: clock,
  gate: PauseGate(settings, media),
  cutoffMs: settings.cutoffMs,
  onProgress: onProgress,
  onSettled: (item) async {
    await db.putRemote(
      RemoteAsset(
        remoteId: item.remoteId ?? 'unknown-${item.localId}',
        checksum: item.checksum,
        name: item.name,
        takenMs: item.takenMs,
        video: isVideoName(item.name),
      ),
    );
    await onSettled?.call(item);
  },
);

/// Scan the library, hash what is new, ask the server what it holds and queue the rest.
Future<void> prepareQueue(
  SyncService sync,
  ImmichHttpApi api,
  UploadEngine engine, {
  void Function(int done, int total)? onHash,
}) async {
  await sync.scan();
  await sync.hashPending(onProgress: onHash);
  await sync.refreshRemote(api);
  await engine.recoverStale();
  await engine.enqueue(await sync.db.backupAssets(), {
    for (final r in await sync.db.remoteAssets()) r.checksum,
    ...await sync.db.trashed(),
  });
}

/// How many device files the chosen start date leaves out.
Future<int> leftOutOf(AppDb db, AppSettings settings) async => countLeftOut(
  await db.backupAssets(),
  {for (final r in await db.remoteAssets()) r.checksum},
  await settings.cutoffMs(),
);

/// Holds the run lock while [body] runs, and keeps it fresh. Returns null when another run holds it.
Future<T?> withRunLock<T>(
  MediaStoreClient media,
  String owner,
  Future<T> Function() body,
) async {
  if (!await media.acquireRunLock(owner)) return null;
  final beat = Timer.periodic(
    const Duration(seconds: 30),
    (_) => unawaited(media.acquireRunLock(owner)),
  );
  try {
    return await body();
  } finally {
    beat.cancel();
    await media.releaseRunLock(owner);
  }
}

/// One periodic background run: the kept albums first, then new photos when backup is on. Returns
/// true when the job is finished and false when WorkManager should retry it with its own backoff.
Future<bool> runUploadJob({
  AppDb? database,
  MediaStoreClient? media,
  int Function()? clock,
  Duration budget = const Duration(minutes: 8),
}) async {
  final db = database ?? await AppDb.open();
  final settings = AppSettings(db);
  final now = clock ?? () => DateTime.now().millisecondsSinceEpoch;
  final store = media ?? MediaStoreClient();
  try {
    final server = await settings.server();
    if (server == null) return true;
    // Looked at again at the next period.
    if (!await keyMayTravel(settings, store, server.url)) return true;
    final api = apiFor(server, settings, store);
    final deadline = now() + budget.inMilliseconds;
    final kept = await runKeep(
      db,
      store,
      settings,
      api,
      owner: 'worker',
      deadlineMs: deadline,
    );
    if (kept?.block == KeepBlock.auth) return true;
    // No report with albums kept means another run holds them: look again later.
    final keptDone = kept == null
        ? (await SqliteKeepStore(db).albums()).isEmpty
        // A server that is away is worth another look soon; the other holds are not.
        : kept.block == KeepBlock.none
        ? !kept.moreWork
        : kept.block != KeepBlock.server;
    if (!await settings.flag(SettingKeys.backupOn)) return keptDone;
    final finished = await withRunLock(store, 'worker', () async {
      final engine = engineFor(db, api, settings, now, media: store);
      await prepareQueue(SyncService(db: db, media: store), api, engine);
      final report = await engine.run(deadlineMs: deadline);
      await db.putSetting(SettingKeys.lastRun, report.toString());
      if (report.block == RunBlock.auth) {
        await db.putSetting(SettingKeys.authFailed, '1');
        return true;
      }
      return !report.moreWork || report.block == RunBlock.gate;
    });
    // Another run is already sending: nothing left for this one to do.
    return keptDone && (finished ?? true);
  } on ApiException catch (e) {
    await db.putSetting(SettingKeys.lastRun, e.toString());
    return e.kind == ApiFailure.auth || e.kind == ApiFailure.rejected;
  } finally {
    if (database == null) await db.close();
  }
}
