import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../config.dart';
import '../data/app_db.dart';
import '../data/settings.dart';
import '../data/sync_service.dart';
import 'backlog_run.dart';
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
      result = await _run(db, MediaStoreClient());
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

Future<BacklogResult> _run(AppDb db, MediaStoreClient media) async {
  final settings = AppSettings(db);
  final server = await settings.server();
  if (server == null) {
    return const BacklogResult('Backup stopped', 'No server is set.');
  }
  var shown = DateTime(0);
  void report(String text, int done, int total) {
    // Android drops notification updates that come faster than a few a second.
    final now = DateTime.now();
    if (now.difference(shown).inMilliseconds < 800 && done != total) return;
    shown = now;
    unawaited(
      _backlogChannel.invokeMethod<void>('progress', <String, Object?>{
        'text': text,
        'done': done,
        'total': total,
      }),
    );
  }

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
