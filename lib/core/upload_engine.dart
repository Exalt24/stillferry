import 'dart:async';

import 'models.dart';

/// Lifecycle of one photo in the upload queue.
///
///     pending -> inFlight -> done
///                  |  \-> retryWait -> inFlight -> ...
///                  |  \-> failed
///   (a killed process leaves inFlight; recoverStale puts it back to pending)
enum UploadStatus { pending, inFlight, retryWait, done, failed }

/// Why a call to the server did not work, which decides what the queue does about it.
enum ApiFailure {
  /// No connection, reset, DNS: retry later.
  network,

  /// The call took too long: retry later.
  timeout,

  /// 5xx or 429: retry later.
  server,

  /// 401 or 403: the whole run stops and no photo is charged an attempt.
  auth,

  /// Another 4xx: this photo will never be accepted as sent.
  rejected,

  /// The server's certificate is not one Android trusts.
  certificate,

  /// Something answered at the address, but it is not an Immich server.
  notImmich,

  /// A plain HTTP server, and a network the person has not said is theirs: nothing was sent.
  awayFromHome,
}

class ApiException implements Exception {
  const ApiException(this.kind, [this.message = '', this.status]);

  final ApiFailure kind;
  final String message;
  final int? status;

  @override
  String toString() => 'ApiException(${kind.name} ${status ?? ''}: $message)';
}

class CheckRequest {
  const CheckRequest(this.id, this.checksum);

  final int id;
  final String checksum;
}

class CheckVerdict {
  const CheckVerdict({
    required this.id,
    required this.accept,
    this.remoteId,
    this.trashed = false,
  });

  final int id;

  /// True when the server wants the file; false when it already holds it.
  final bool accept;
  final String? remoteId;

  /// The server holds the file, but in its trash, which is emptied after a while.
  final bool trashed;
}

class UploadRequest {
  const UploadRequest({
    required this.localId,
    required this.path,
    required this.name,
    required this.takenMs,
    required this.modifiedMs,
    required this.checksum,
    this.uploadUrl,
  });

  final int localId;
  final String path;
  final String name;
  final int takenMs;
  final int modifiedMs;
  final String checksum;

  /// Where an earlier, unfinished resumable upload of this file lives on the server.
  final String? uploadUrl;
}

class UploadOutcome {
  const UploadOutcome({required this.remoteId, required this.duplicate});

  final String remoteId;
  final bool duplicate;
}

/// The two Immich calls the queue needs. The HTTP version lives in `data/immich_http.dart`.
abstract class ImmichApi {
  Future<List<CheckVerdict>> checkBulk(List<CheckRequest> requests);

  /// [onUploadUrl] is told where a resumable upload lives (and null when it is gone), so that a later
  /// run can continue it. When [halt] completes, a file still on its way is given up on.
  Future<UploadOutcome> upload(
    UploadRequest request, {
    Future<void> Function(String? uploadUrl)? onUploadUrl,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  });
}

class UploadItem {
  const UploadItem({
    required this.localId,
    required this.checksum,
    required this.path,
    required this.name,
    required this.takenMs,
    required this.modifiedMs,
    this.status = UploadStatus.pending,
    this.attempts = 0,
    this.nextAttemptMs = 0,
    this.leasedMs = 0,
    this.remoteId,
    this.lastError,
    this.duplicate = false,
    this.uploadUrl,
  });

  final String? uploadUrl;
  final int localId;
  final String checksum;
  final String path;
  final String name;
  final int takenMs;
  final int modifiedMs;
  final UploadStatus status;
  final int attempts;
  final int nextAttemptMs;
  final int leasedMs;
  final String? remoteId;
  final String? lastError;

  /// True when the server already held the photo, so nothing was sent.
  final bool duplicate;

  /// The same bytes found in [file]: waiting again, with a fresh count of tries.
  UploadItem movedTo(LocalAsset file) => UploadItem(
    localId: file.id,
    checksum: checksum,
    path: file.path,
    name: file.name,
    takenMs: file.takenMs,
    modifiedMs: file.modifiedMs,
    uploadUrl: uploadUrl,
  );

  UploadItem copyWith({
    UploadStatus? status,
    int? attempts,
    int? nextAttemptMs,
    int? leasedMs,
    String? remoteId,
    String? lastError,
    bool clearError = false,
    bool? duplicate,
    String? uploadUrl,
    bool clearUploadUrl = false,
  }) => UploadItem(
    localId: localId,
    checksum: checksum,
    path: path,
    name: name,
    takenMs: takenMs,
    modifiedMs: modifiedMs,
    status: status ?? this.status,
    attempts: attempts ?? this.attempts,
    nextAttemptMs: nextAttemptMs ?? this.nextAttemptMs,
    leasedMs: leasedMs ?? this.leasedMs,
    remoteId: remoteId ?? this.remoteId,
    lastError: clearError ? null : (lastError ?? this.lastError),
    duplicate: duplicate ?? this.duplicate,
    uploadUrl: clearUploadUrl ? null : (uploadUrl ?? this.uploadUrl),
  );
}

abstract class UploadStore {
  Future<List<UploadItem>> items();

  Future<void> put(UploadItem item);

  Future<void> remove(int localId);
}

/// What holds transfers back right now: the person's own pause or Stop, the network, the charger.
enum Hold { none, paused, stopped, wifi, network, charger, off }

/// Decides whether the run may use the network right now (unmetered only, charging, battery).
abstract class RunGate {
  Future<bool> allowed();
}

class AlwaysAllowed implements RunGate {
  const AlwaysAllowed();

  @override
  Future<bool> allowed() async => true;
}

/// Retry timing: the wait doubles with every failed attempt and stops growing at [capMs].
class RetryPolicy {
  const RetryPolicy({
    this.baseMs = 30000,
    this.capMs = 3600000,
    this.maxAttempts = 12,
  });

  final int baseMs;
  final int capMs;
  final int maxAttempts;

  /// Wait after `attempts` failures so far (at least 1).
  int backoffMs(int attempts) {
    var wait = baseMs;
    for (var i = 1; i < attempts; i++) {
      wait *= 2;
      if (wait >= capMs) return capMs;
    }
    return wait < capMs ? wait : capMs;
  }
}

enum RunBlock { none, gate, auth }

class RunReport {
  RunReport({
    this.checked = 0,
    this.uploaded = 0,
    this.duplicates = 0,
    this.retried = 0,
    this.failed = 0,
    this.block = RunBlock.none,
    this.moreWork = false,
    this.nextDueMs,
  });

  int checked;
  int uploaded;
  int duplicates;
  int retried;
  int failed;
  RunBlock block;

  /// Something is still pending or waiting for a retry, so the job should be rescheduled.
  bool moreWork;

  /// Earliest time a waiting photo becomes due again.
  int? nextDueMs;

  @override
  String toString() =>
      'RunReport(checked $checked, uploaded $uploaded, duplicates $duplicates, retried $retried, failed $failed, block ${block.name}, moreWork $moreWork)';
}

/// The upload queue: check what the server already holds, send the rest, survive faults and kills.
class UploadEngine {
  UploadEngine({
    required this.store,
    required this.api,
    required this.nowMs,
    this.policy = const RetryPolicy(),
    this.gate = const AlwaysAllowed(),
    this.batchSize = 50,
    this.onSettled,
    this.onProgress,
    this.cutoffMs,
    this.watch = const Duration(seconds: 2),
  });

  /// How often the gate is asked while one file is going out, so a pause or a lost Wi-Fi stops a
  /// large video in the middle.
  final Duration watch;

  /// Files taken before this are neither queued nor sent. Read again before every batch and every
  /// file, so a date changed during a run counts at once. Null takes everything.
  final Future<int> Function()? cutoffMs;

  Future<int> cutoff() async => await cutoffMs?.call() ?? 0;

  final UploadStore store;
  final ImmichApi api;
  final int Function() nowMs;
  final RetryPolicy policy;
  final RunGate gate;
  final int batchSize;

  /// Called after a photo is stored as done (uploaded, or found on the server already).
  final Future<void> Function(UploadItem item)? onSettled;

  /// Bytes sent of the file being uploaded now.
  final void Function(UploadItem item, int sent, int total)? onProgress;

  /// Adds files that have a checksum, are not on the server and are not queued yet. One queue entry
  /// per checksum: two files with the same content share one upload. A file that was edited since it
  /// was queued has a new checksum and gets a fresh entry.
  Future<int> enqueue(
    Iterable<LocalAsset> local,
    Set<String> remoteChecksums,
  ) async {
    final from = await cutoff();
    final files = local.toList();
    await _followFiles(files, from);
    final existing = await store.items();
    final queuedById = <int, String>{
      for (final i in existing) i.localId: i.checksum,
    };
    // A waiting row that is now too old must not stand in for a newer file with the same content.
    final knownChecksums = <String>{
      for (final i in existing)
        if (i.takenMs >= from || i.status == UploadStatus.done) i.checksum,
    };
    var added = 0;
    for (final l in files) {
      final c = l.checksum;
      if (c == null || l.takenMs < from) continue;
      if (remoteChecksums.contains(c)) continue;
      if (queuedById[l.id] == c || knownChecksums.contains(c)) continue;
      await store.put(
        UploadItem(
          localId: l.id,
          checksum: c,
          path: l.path,
          name: l.name,
          takenMs: l.takenMs,
          modifiedMs: l.modifiedMs,
        ),
      );
      queuedById[l.id] = c;
      knownChecksums.add(c);
      added++;
    }
    return added;
  }

  /// A row that is not sent yet follows its bytes: to the new path of a moved or renamed file, to the
  /// other of two identical files, or out of the queue when no file holds them any more.
  Future<void> _followFiles(List<LocalAsset> files, int from) async {
    final byId = {for (final f in files) f.id: f};
    // Newer first, so a row never moves to a copy the start date leaves out while another is in.
    final byChecksum = <String, LocalAsset>{};
    for (final f in files) {
      final c = f.checksum;
      if (c == null) continue;
      final have = byChecksum[c];
      if (have == null || (have.takenMs < from && f.takenMs >= from)) {
        byChecksum[c] = f;
      }
    }
    final gone = <int>[];
    final moved = <UploadItem>[];
    for (final row in await store.items()) {
      if (row.status == UploadStatus.done) continue;
      final here = byId[row.localId];
      // Not read this time: nothing says it changed.
      if (here != null && here.checksum == null) continue;
      final same = here != null && here.checksum == row.checksum;
      if (same && here.path == row.path) continue;
      final next = same ? here : byChecksum[row.checksum];
      gone.add(row.localId);
      if (next != null) moved.add(row.movedTo(next));
    }
    for (final id in gone) {
      await store.remove(id);
    }
    for (final row in moved) {
      await store.put(row);
    }
  }

  /// Gives every file that was given up on another round of tries.
  Future<int> retryFailed() async {
    var n = 0;
    for (final i in await store.items()) {
      if (i.status == UploadStatus.failed) {
        await store.put(
          i.copyWith(
            status: UploadStatus.pending,
            attempts: 0,
            clearError: true,
          ),
        );
        n++;
      }
    }
    return n;
  }

  /// A killed process leaves entries in flight. Entries leased longer ago than [leaseMs] go back to
  /// pending without costing an attempt; [leaseMs] 0 takes every one (the worker is the only runner).
  Future<int> recoverStale({int leaseMs = 0}) async {
    final now = nowMs();
    var n = 0;
    for (final i in await store.items()) {
      if (i.status == UploadStatus.inFlight && now - i.leasedMs >= leaseMs) {
        await store.put(i.copyWith(status: UploadStatus.pending));
        n++;
      }
    }
    return n;
  }

  bool _due(UploadItem i, int now) =>
      i.status == UploadStatus.pending ||
      (i.status == UploadStatus.retryWait && i.nextAttemptMs <= now);

  /// Taken once and never finished, with no place on the server to carry on from: the process was
  /// ended while the whole file went in one request.
  bool _cutOff(UploadItem i) =>
      i.status == UploadStatus.pending && i.leasedMs > 0 && i.uploadUrl == null;

  /// Newest first, with the files that were cut off behind the others, so one video too large for a
  /// background run does not hold back every photo older than it.
  int _order(UploadItem a, UploadItem b) {
    final last = (_cutOff(a) ? 1 : 0) - (_cutOff(b) ? 1 : 0);
    return last != 0 ? last : b.takenMs.compareTo(a.takenMs);
  }

  Future<RunReport> run({int? deadlineMs}) async {
    final report = RunReport();
    while (true) {
      final now = nowMs();
      if (deadlineMs != null && now >= deadlineMs) break;
      if (!await gate.allowed()) {
        report.block = RunBlock.gate;
        break;
      }
      final from = await cutoff();
      final all = await store.items();
      final due = all.where((i) => i.takenMs >= from && _due(i, now)).toList()
        ..sort(_order);
      if (due.isEmpty) break;
      final stop = await _runBatch(due.take(batchSize).toList(), report);
      if (stop) break;
    }
    final from = await cutoff();
    final left = [
      for (final i in await store.items())
        if (i.takenMs >= from) i,
    ];
    report.moreWork =
        report.block != RunBlock.none ||
        left.any(
          (i) =>
              i.status == UploadStatus.pending ||
              i.status == UploadStatus.retryWait,
        );
    for (final i in left) {
      final next = report.nextDueMs;
      if (i.status == UploadStatus.retryWait &&
          (next == null || i.nextAttemptMs < next)) {
        report.nextDueMs = i.nextAttemptMs;
      }
    }
    return report;
  }

  /// Returns true when the run must stop (auth failure or the gate closed).
  Future<bool> _runBatch(List<UploadItem> batch, RunReport report) async {
    List<CheckVerdict> verdicts;
    try {
      verdicts = await api.checkBulk([
        for (final i in batch) CheckRequest(i.localId, i.checksum),
      ]);
    } on ApiException catch (e) {
      if (e.kind == ApiFailure.auth) {
        report.block = RunBlock.auth;
        return true;
      }
      if (e.kind == ApiFailure.awayFromHome) {
        report.block = RunBlock.gate;
        return true;
      }
      for (final i in batch) {
        await _fail(i, e, report);
      }
      return false;
    }
    report.checked += batch.length;
    final byId = <int, CheckVerdict>{for (final v in verdicts) v.id: v};
    final toSend = <UploadItem>[];
    for (final i in batch) {
      final v = byId[i.localId];
      if (v == null) {
        await _fail(
          i,
          const ApiException(ApiFailure.server, 'no verdict for this photo'),
          report,
        );
      } else if (!v.accept) {
        final settled = i.copyWith(
          status: UploadStatus.done,
          remoteId: v.remoteId,
          duplicate: true,
          clearError: true,
        );
        await store.put(settled);
        await onSettled?.call(settled);
        report.duplicates++;
      } else {
        toSend.add(i);
      }
    }
    for (final i in toSend) {
      if (!await gate.allowed()) {
        report.block = RunBlock.gate;
        return true;
      }
      if (i.takenMs < await cutoff()) continue;
      var leased = i.copyWith(status: UploadStatus.inFlight, leasedMs: nowMs());
      await store.put(leased);
      final halt = Completer<void>();
      final watching = Timer.periodic(watch, (_) async {
        if (!await gate.allowed() && !halt.isCompleted) halt.complete();
      });
      try {
        final out = await api.upload(
          UploadRequest(
            localId: i.localId,
            path: i.path,
            name: i.name,
            takenMs: i.takenMs,
            modifiedMs: i.modifiedMs,
            checksum: i.checksum,
            uploadUrl: i.uploadUrl,
          ),
          onUploadUrl: (url) async {
            leased = leased.copyWith(
              uploadUrl: url,
              clearUploadUrl: url == null,
            );
            await store.put(leased);
          },
          onProgress: onProgress == null
              ? null
              : (sent, total) => onProgress!(i, sent, total),
          halt: halt.future,
        );
        final settled = leased.copyWith(
          status: UploadStatus.done,
          remoteId: out.remoteId,
          duplicate: out.duplicate,
          clearError: true,
        );
        await store.put(settled);
        await onSettled?.call(settled);
        if (out.duplicate) {
          report.duplicates++;
        } else {
          report.uploaded++;
        }
      } on ApiException catch (e) {
        // Held, not failed: it waits its turn again and no try is spent.
        final held = halt.isCompleted || e.kind == ApiFailure.awayFromHome;
        if (held || e.kind == ApiFailure.auth) {
          await store.put(
            leased.copyWith(status: UploadStatus.pending, leasedMs: 0),
          );
          report.block = e.kind == ApiFailure.auth
              ? RunBlock.auth
              : RunBlock.gate;
          return true;
        }
        await _fail(leased, e, report);
      } finally {
        watching.cancel();
      }
    }
    return false;
  }

  Future<void> _fail(UploadItem item, ApiException e, RunReport report) async {
    if (e.kind == ApiFailure.rejected) {
      await store.put(
        item.copyWith(status: UploadStatus.failed, lastError: e.toString()),
      );
      report.failed++;
      return;
    }
    final attempts = item.attempts + 1;
    if (attempts >= policy.maxAttempts) {
      await store.put(
        item.copyWith(
          status: UploadStatus.failed,
          attempts: attempts,
          lastError: e.toString(),
        ),
      );
      report.failed++;
      return;
    }
    await store.put(
      item.copyWith(
        status: UploadStatus.retryWait,
        attempts: attempts,
        nextAttemptMs: nowMs() + policy.backoffMs(attempts),
        lastError: e.toString(),
      ),
    );
    report.retried++;
  }
}
