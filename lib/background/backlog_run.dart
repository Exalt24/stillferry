import 'dart:async';

import '../core/since.dart';
import '../core/upload_engine.dart';

/// How a backlog run ended, in the words shown in its last notification.
class BacklogResult {
  const BacklogResult(this.title, this.text, {this.keyRefused = false});

  final String title;
  final String text;
  final bool keyRefused;
}

/// The loop behind "back up everything now": keeps going until the queue is empty, waiting out an
/// unreachable server instead of spending the files' tries on it. No Flutter imports, so it is tested
/// with stand-ins.
class BacklogRun {
  BacklogRun({
    required this.prepare,
    required this.ping,
    required this.engine,
    required this.nowMs,
    required this.report,
    this.wait = Future<void>.delayed,
    this.maxUnreachable = 60,
    this.leftOut,
  });

  /// How many files the start date leaves out, for the last notification.
  final Future<int> Function()? leftOut;

  /// Scan, hash, compare with the server and queue.
  final Future<void> Function() prepare;

  /// Throws [ApiException] when the server cannot be used.
  final Future<void> Function() ping;
  final UploadEngine engine;
  final int Function() nowMs;

  /// Progress for the notification: a line of text and done of total.
  final void Function(String text, int done, int total) report;
  final Future<void> Function(Duration) wait;

  /// Half minute waits for a silent server before giving up (30 minutes).
  final int maxUnreachable;

  int _total = 0;
  int _done = 0;

  /// Call after each file is settled.
  Future<void> settled() async {
    _done++;
    report('$_done of $_total', _done, _total);
  }

  /// Call with the bytes of the file being sent.
  void progress(UploadItem item, int sent, int total) {
    final percent = total == 0 ? 100 : sent * 100 ~/ total;
    report('$_done of $_total, ${item.name} $percent%', _done, _total);
  }

  Future<BacklogResult> run() async {
    var unreachable = 0;
    var prepared = false;
    while (true) {
      try {
        await ping();
        if (!prepared) {
          await prepare();
          prepared = true;
          final from = await engine.cutoff();
          _total = (await engine.store.items())
              .where(
                (i) =>
                    i.takenMs >= from &&
                    i.status != UploadStatus.done &&
                    i.status != UploadStatus.failed,
              )
              .length;
          report('0 of $_total', 0, _total);
        }
        unreachable = 0;
      } on ApiException catch (e) {
        if (e.kind == ApiFailure.auth) return _refused;
        if (e.kind == ApiFailure.certificate ||
            e.kind == ApiFailure.notImmich ||
            ++unreachable > maxUnreachable) {
          return const BacklogResult(
            'Backup stopped',
            'The server could not be reached. Open Stillferry and check the address.',
          );
        }
        report('Waiting for the server', _done, _total);
        await wait(const Duration(seconds: 30));
        continue;
      }
      final result = await engine.run();
      if (result.block == RunBlock.auth) return _refused;
      if (result.block == RunBlock.gate) {
        return const BacklogResult(
          'Backup paused',
          'Uploads are paused in Stillferry.',
        );
      }
      if (!result.moreWork) break;
      final due = result.nextDueMs;
      final pause = due == null ? 5000 : (due - nowMs()).clamp(1000, 300000);
      report('Waiting to try again, $_done of $_total', _done, _total);
      await wait(Duration(milliseconds: pause));
    }
    final from = await engine.cutoff();
    final failed = (await engine.store.items())
        .where((i) => i.takenMs >= from && i.status == UploadStatus.failed)
        .length;
    final note = leftOutNote(await leftOut?.call() ?? 0);
    if (failed > 0) {
      return BacklogResult(
        'Backup finished with problems',
        '$failed ${failed == 1 ? 'file is' : 'files are'} not on your server. Open Stillferry to see why.$note',
      );
    }
    return BacklogResult(
      'Backup finished',
      (_total == 0
              // Not "all is there": a file deleted on the server is left out of the queue on purpose.
              ? 'Nothing new to send.'
              : '$_done ${_done == 1 ? 'file is' : 'files are'} now on your server.') +
          note,
    );
  }

  static const BacklogResult _refused = BacklogResult(
    'Backup stopped',
    // COPY-OK: "API key" is the name Immich itself gives the thing to enter
    'The server refused the API key. Open Stillferry and enter it again.',
    keyRefused: true,
  );
}
