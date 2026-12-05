import 'package:stillferry_media/stillferry_media.dart';

import '../config.dart';
import '../core/models.dart';
import '../core/upload_engine.dart';
import '../data/app_db.dart';
import '../data/immich_http.dart';
import '../data/settings.dart';
import '../data/sync_service.dart';

/// Lets the user pause uploads: the engine checks it before every batch and every photo.
class PauseGate implements RunGate {
  PauseGate(this._settings);

  final AppSettings _settings;

  @override
  Future<bool> allowed() async => !await _settings.flag(SettingKeys.paused);
}

/// One background run: scan the library, hash what is new, list the server, queue what is missing
/// and send it. Returns true when the job is finished and false when WorkManager should retry it
/// with its own backoff (photos are still waiting).
Future<bool> runUploadJob({
  AppDb? database,
  MediaStoreClient? media,
  int Function()? clock,
  Duration budget = const Duration(minutes: 8),
}) async {
  final db = database ?? await AppDb.open();
  final settings = AppSettings(db);
  final now = clock ?? () => DateTime.now().millisecondsSinceEpoch;
  try {
    final server = await settings.server();
    if (server == null) return true;
    final api = ImmichHttpApi(baseUrl: server.url, apiKey: server.apiKey);
    final sync = SyncService(
      db: db,
      media: media ?? MediaStoreClient(),
      scanPageSize: 400,
    );
    await sync.scan();
    await sync.hashPending();
    final remote = await api.listRemote();
    await db.replaceRemote(remote);
    final engine = UploadEngine(
      store: SqliteUploadStore(db),
      api: api,
      nowMs: now,
      gate: PauseGate(settings),
      onSettled: (item) => db.putRemote(
        RemoteAsset(
          remoteId: item.remoteId ?? 'unknown-${item.localId}',
          checksum: item.checksum,
          name: item.name,
          takenMs: item.takenMs,
        ),
      ),
    );
    await engine.recoverStale();
    await engine.enqueue(await db.localAssets(), {
      for (final r in remote) r.checksum,
    });
    final report = await engine.run(deadlineMs: now() + budget.inMilliseconds);
    await db.putSetting(SettingKeys.lastRun, report.toString());
    if (report.block == RunBlock.auth) {
      await db.putSetting(SettingKeys.authFailed, '1');
      return true;
    }
    return !report.moreWork || report.block == RunBlock.gate;
  } on ApiException catch (e) {
    await db.putSetting(SettingKeys.lastRun, e.toString());
    return e.kind == ApiFailure.auth || e.kind == ApiFailure.rejected;
  } finally {
    if (database == null) await db.close();
  }
}
