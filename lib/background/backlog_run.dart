import 'dart:async';

import '../core/keep_engine.dart';
import '../core/since.dart';
import '../core/upload_engine.dart';

/// How a backlog run ended, in the words shown in its last notification.
class BacklogResult {
  const BacklogResult(
    this.title,
    this.text, {
    this.keyRefused = false,
    this.ok = false,
  });

  final String title;
  final String text;
  final bool keyRefused;

  /// Nothing is left that the person should know about.
  final bool ok;
}

BacklogResult _wifi(String what) => BacklogResult(
  'Waiting for Wi-Fi',
  '$what carry on when this phone is on Wi-Fi.',
);

/// A plain HTTP server and a network nobody called theirs.
const BacklogResult awayResult = BacklogResult(
  'Waiting for your home network',
  'Open Stillferry on your home network to carry on.',
);

String _items(int n) => n == 1 ? '1 item' : '$n items';

/// What the kept albums' side of a long run says, from what is really on the phone. "Up to date" is
/// said only when every kept album was checked and every file it asks for is there. Null when nothing
/// is kept.
BacklogResult? downloadsResult(
  KeepReport? report, {
  required Hold hold,
  required List<KeptAlbum> albums,
  required List<KeptFile> files,
}) {
  if (albums.isEmpty) return null;
  int count(KeptState state) => files.where((f) => f.state == state).length;
  int problems(AlbumProblem problem) =>
      albums.where((a) => a.problem == problem).length;
  switch (report?.block) {
    case KeepBlock.auth:
      return const BacklogResult(
        'Downloads stopped',
        'The server refused your key. Open Stillferry and enter it again.',
      );
    case KeepBlock.space:
      return const BacklogResult(
        'Downloads stopped',
        'Not enough space on this phone.',
      );
    case KeepBlock.server:
      return _serverAway;
    case KeepBlock.gate:
      return switch (hold) {
        Hold.wifi => _wifi('Downloads'),
        Hold.network => awayResult,
        Hold.charger => const BacklogResult(
          'Waiting for the charger',
          'Downloads carry on when this phone is charging.',
        ),
        _ => const BacklogResult(
          'Downloads paused',
          'Open Stillferry to carry on.',
        ),
      };
    case KeepBlock.none:
    case null:
      break;
  }
  if (problems(AlbumProblem.unreachable) > 0) return _serverAway;
  final unchecked =
      problems(AlbumProblem.gone) + problems(AlbumProblem.incomplete);
  if (unchecked > 0) {
    return BacklogResult(
      'Some albums were not checked',
      '${unchecked == 1 ? '1 album' : '$unchecked albums'} could not be read from your server. Open Stillferry to see why.',
    );
  }
  final failed = count(KeptState.failed);
  if (failed > 0) {
    return BacklogResult(
      'Downloads finished with problems',
      '${_items(failed)} could not be downloaded. Open Stillferry to try again.',
    );
  }
  if ((report?.moreWork ?? false) ||
      count(KeptState.waiting) + count(KeptState.retry) > 0) {
    return const BacklogResult(
      'Some downloads are waiting',
      'Open Stillferry to see why.',
    );
  }
  final held = albums.fold<int>(0, (sum, a) => sum + a.held.length);
  if (held > 0) {
    return BacklogResult(
      'Your answer is needed',
      'Open Stillferry to choose what happens to ${_items(held)} no longer listed.',
    );
  }
  final lost = count(KeptState.lost);
  if (lost > 0) {
    return BacklogResult(
      'Some items are not on this phone',
      '${_items(lost)} removed from this phone. Open Stillferry to download again.',
    );
  }
  final capped = count(KeptState.capped);
  if (capped > 0) {
    return BacklogResult(
      'Storage limit reached',
      '${_items(capped)} left out by your storage limit.',
    );
  }
  return const BacklogResult(
    'Albums up to date',
    'Your kept albums are on this phone.',
    ok: true,
  );
}

const BacklogResult _serverAway = BacklogResult(
  'Waiting for the server',
  'Downloads carry on when your server answers.',
);

/// One notification for a run that did both: a problem on either side is never behind a success.
BacklogResult bothResults(BacklogResult backup, BacklogResult? downloads) {
  if (downloads == null || downloads.ok) return backup;
  if (backup.ok) {
    return BacklogResult(downloads.title, '${downloads.text} ${backup.text}');
  }
  return BacklogResult(
    backup.title,
    '${backup.text} ${downloads.text}',
    keyRefused: backup.keyRefused,
  );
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
    this.held,
  });

  /// Why the gate holds uploads, for the last notification.
  final Future<Hold> Function()? held;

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
    var looked = false;
    while (true) {
      try {
        await ping();
        if (!prepared) {
          await prepare();
          prepared = true;
          final from = await engine.cutoff();
          _total =
              _done +
              (await engine.store.items())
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
        if (e.kind == ApiFailure.awayFromHome) return awayResult;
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
        return switch (await held?.call() ?? Hold.paused) {
          Hold.off => const BacklogResult(
            'Backup off',
            'Back up this phone was switched off.',
            ok: true,
          ),
          Hold.wifi => _wifi('Uploads'),
          Hold.network => awayResult,
          Hold.stopped => const BacklogResult(
            'Backup stopped',
            'You pressed Stop. Open Stillferry to carry on.',
          ),
          _ => const BacklogResult(
            'Backup paused',
            'Uploads are paused in Stillferry.',
          ),
        };
      }
      if (!result.moreWork) {
        // A file moved or deleted while the run was going is followed before it is called a problem.
        if (!looked &&
            (await engine.store.items()).any(
              (i) => i.status == UploadStatus.failed,
            )) {
          looked = true;
          prepared = false;
          continue;
        }
        break;
      }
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
      ok: true,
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
