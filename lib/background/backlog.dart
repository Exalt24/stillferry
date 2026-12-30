import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../config.dart';
import '../core/keep_engine.dart';
import '../core/upload_engine.dart';
import '../data/keep_store.dart';
import '../data/app_db.dart';
import '../data/settings.dart';
import '../data/sync_service.dart';
import 'backlog_run.dart';
import 'keep_run.dart';
import 'upload_job.dart';

const MethodChannel _backlogChannel = MethodChannel(
  'dev.exalt24.stillferry/backlog',
);

/// Entry point of the second Flutter engine that the Kotlin job or service starts (Backlog.kt).
@pragma('vm:entry-point')
Future<void> backlogMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  // It may have been a run for the downloads alone, so neither side is named.
  var result = const BacklogResult(
    'Something went wrong',
    'Open Stillferry and try again.',
  );
  // 'finished' must always be sent: the Android job stays "running" until it is.
  try {
    final db = await AppDb.open();
    try {
      result = await _both(db, MediaStoreClient());
    } finally {
      await db.close();
    }
  } on Object catch (e, s) {
    debugPrint('backlog failed: $e\n$s');
  }
  await _backlogChannel.invokeMethod<void>('finished', <String, Object?>{
    'title': result.title,
    'text': result.text,
  });
}

var _shown = DateTime(0);

void _progress(String text, int done, int total, {bool downloading = false}) {
  // Android drops notification updates that come faster than a few a second.
  final now = DateTime.now();
  if (now.difference(_shown).inMilliseconds < 800 && done != total) return;
  _shown = now;
  unawaited(
    _backlogChannel.invokeMethod<void>('progress', <String, Object?>{
      'text': text,
      'done': done,
      'total': total,
      'downloading': downloading,
    }),
  );
}

/// Kept albums first, then backup when it is on, then whatever was kept while that ran.
Future<BacklogResult> _both(AppDb db, MediaStoreClient media) async {
  final settings = AppSettings(db);
  final server = await settings.server();
  if (server == null) {
    return const BacklogResult('Stopped', 'No server is set.');
  }
  if (!await keyMayTravel(settings, media, server.url)) return awayResult;
  Future<KeepReport?> keep() async {
    final api = apiFor(server, settings, media);
    try {
      return await runKeep(
        db,
        media,
        settings,
        api,
        owner: 'backlog',
        onProgress: (file, done, total, received) => _progress(
          '$done of $total, ${file.name}',
          done,
          total,
          downloading: true,
        ),
      );
    } finally {
      api.close();
    }
  }

  final albums = SqliteKeepStore(db);
  // Null with albums kept means another run holds them: nothing can be said until it is done.
  Future<KeepReport?> settledKeep() async {
    while (true) {
      final report = await keep();
      if (report != null || (await albums.albums()).isEmpty) return report;
      _progress('Waiting for the run in progress', 0, 0);
      await Future<void>.delayed(const Duration(seconds: 5));
    }
  }

  Future<BacklogResult?> downloads(KeepReport? report) async => downloadsResult(
    report,
    hold: await KeepGate(settings, media).hold(),
    albums: await albums.albums(),
    files: await albums.files(),
  );

  var kept = await settledKeep();
  if (await settings.flag(SettingKeys.backupOn) &&
      kept?.block != KeepBlock.auth) {
    final held = await PauseGate(settings, media).hold();
    // A run started for the downloads alone says how those went.
    if (kept == null || (held != Hold.paused && held != Hold.stopped)) {
      final backup = await _run(db, media, settings, server);
      kept = await settledKeep();
      return bothResults(backup, await downloads(kept));
    }
  }
  return await downloads(kept) ??
      const BacklogResult(
        'Done',
        'No albums are kept on this phone.',
        ok: true,
      );
}

Future<BacklogResult> _run(
  AppDb db,
  MediaStoreClient media,
  AppSettings settings,
  ServerConfig server,
) async {
  const report = _progress;

  final api = apiFor(server, settings, media);
  int clock() => DateTime.now().millisecondsSinceEpoch;
  late final BacklogRun run;
  final engine = engineFor(
    db,
    api,
    settings,
    clock,
    onSettled: (_) => run.settled(),
    onProgress: (item, sent, total) => run.progress(item, sent, total),
    media: media,
  );
  final sync = SyncService(db: db, media: media);
  run = BacklogRun(
    prepare: () => prepareQueue(
      sync,
      api,
      engine,
      onHash: (done, total) =>
          report('Checking files $done of $total', done, total),
    ),
    ping: api.serverVersion,
    leftOut: () => leftOutOf(db, settings),
    held: PauseGate(settings, media).hold,
    engine: engine,
    nowMs: clock,
    report: report,
  );
  while (true) {
    final result = await withRunLock(media, 'backlog', () async {
      report('Getting ready', 0, 0);
      return run.run();
    });
    if (result != null) {
      await db.putSetting(SettingKeys.lastRun, result.text);
      if (result.keyRefused) {
        await db.putSetting(SettingKeys.authFailed, '1');
      }
      return result;
    }
    report('Waiting for the run in progress', 0, 0);
    await Future<void>.delayed(const Duration(seconds: 5));
  }
}
