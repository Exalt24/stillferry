import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../config.dart';
import '../core/keep_engine.dart';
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
  var result = const BacklogResult(
    'Backup stopped',
    'Something went wrong. Open Stillferry and try again.',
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
  Future<KeepReport?> keep() async {
    final api = apiFor(server);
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

  var kept = await keep();
  if (await settings.flag(SettingKeys.backupOn) &&
      kept?.block != KeepBlock.auth) {
    final backup = await _run(db, media, settings, server);
    kept = await keep() ?? kept;
    return backup;
  }
  if (kept?.block == KeepBlock.gate &&
      await settings.flag(SettingKeys.wifiOnly, fallback: true) &&
      await media.isMetered()) {
    return const BacklogResult(
      'Waiting for Wi-Fi',
      'Downloads carry on when this phone is on Wi-Fi.',
    );
  }
  return switch (kept?.block) {
    KeepBlock.auth => const BacklogResult(
      'Downloads stopped',
      'The server refused your key. Open Stillferry and enter it again.',
    ),
    KeepBlock.space => const BacklogResult(
      'Downloads stopped',
      'Not enough space on this phone.',
    ),
    KeepBlock.server => const BacklogResult(
      'Waiting for the server',
      'Downloads carry on when your server answers.',
    ),
    KeepBlock.gate => const BacklogResult(
      'Downloads paused',
      'Open Stillferry to carry on.',
    ),
    _ =>
      (kept?.moreWork ?? false) || (kept?.failed ?? 0) > 0
          ? const BacklogResult(
              'Some downloads are waiting',
              'Open Stillferry to see why.',
            )
          : const BacklogResult(
              'Albums up to date',
              'Your kept albums are on this phone.',
            ),
  };
}

Future<BacklogResult> _run(
  AppDb db,
  MediaStoreClient media,
  AppSettings settings,
  ServerConfig server,
) async {
  const report = _progress;

  final api = apiFor(server);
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
