import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';

class FlakyGate implements RunGate {
  FlakyGate(this.rng, this.pClosed);

  final Random rng;
  double pClosed;

  @override
  Future<bool> allowed() async => rng.nextDouble() >= pClosed;
}

/// A row never leaves done or failed, and never loses an attempt.
bool legal(UploadItem from, UploadItem to) {
  if (from.status == UploadStatus.done) {
    return to.status == UploadStatus.done && to.remoteId == from.remoteId;
  }
  if (from.status == UploadStatus.failed) {
    return to.status == UploadStatus.failed;
  }
  return to.attempts >= from.attempts;
}

/// One random world: photos (some with identical content), photos the server already holds, files
/// the server refuses, network faults, a flaky unmetered gate and process kills. Nothing is judged
/// until the faults stop, then the queue must have converged.
Future<void> runWorld(int seed) async {
  final rng = Random(seed);
  final n = 1 + rng.nextInt(70);
  final distinct = max(1, (n * (0.6 + rng.nextDouble() * 0.4)).round());
  final assets = <LocalAsset>[
    for (var i = 0; i < n; i++)
      localAsset(
        i + 1,
        checksum: 'c${rng.nextInt(distinct)}',
        takenMs: 1700000000000 + rng.nextInt(1000000),
      ),
  ];
  final server = FakeServer();
  final checksums = assets.map((a) => a.checksum!).toSet().toList();
  final preloaded = <String>{
    for (final c in checksums)
      if (rng.nextInt(5) == 0) c,
  };
  preloaded.forEach(server.preload);
  final unsupported = <String>{
    for (final c in checksums)
      if (!preloaded.contains(c) && rng.nextInt(12) == 0) c,
  };
  final plan = FaultPlan(
    rng,
    pFault: rng.nextDouble() * 0.3,
    pKill: rng.nextDouble() * 0.08,
    pAuth: rng.nextInt(4) == 0 ? 0.03 : 0,
  );
  final api = FakeApi(server, plan, unsupported: unsupported);
  final gate = FlakyGate(rng, rng.nextDouble() * 0.25);
  final store = MemStore();
  final clock = FakeClock();
  const policy = RetryPolicy();
  final batch = <int>[1, 5, 50][rng.nextInt(3)];

  UploadEngine fresh() => UploadEngine(
    store: store,
    api: api,
    nowMs: clock.call,
    policy: policy,
    gate: gate,
    batchSize: batch,
  );

  var kills = 0;
  var added = 0;
  // Photos arrive over several rounds, like a camera roll growing while the job keeps getting killed.
  final arrivals = [...assets]..shuffle(rng);
  for (var round = 0; round < 40; round++) {
    final engine = fresh();
    await engine.recoverStale();
    final upTo = min(
      arrivals.length,
      ((round + 1) * arrivals.length / 12).ceil(),
    );
    added += await engine.enqueue(arrivals.take(upTo), preloaded);
    try {
      await engine.run();
    } on ProcessKilled {
      kills++;
    }
    clock.now += 2 * policy.capMs;
  }
  // Faults stop: the queue must finish.
  plan
    ..pFault = 0
    ..pKill = 0
    ..pAuth = 0;
  gate.pClosed = 0;
  for (var round = 0; round < 4; round++) {
    final engine = fresh();
    await engine.recoverStale();
    added += await engine.enqueue(assets, preloaded);
    await engine.run();
    clock.now += 2 * policy.capMs;
  }

  final reason = 'seed $seed (n $n, kills $kills)';
  // Every transition the store ever saw was a legal one.
  final last = <int, UploadItem>{};
  for (final w in store.history) {
    final before = last[w.localId];
    if (before != null) {
      expect(
        legal(before, w),
        isTrue,
        reason:
            '$reason: ${before.status.name} -> ${w.status.name} for ${w.localId}',
      );
    }
    expect(w.attempts <= policy.maxAttempts, isTrue, reason: reason);
    last[w.localId] = w;
  }
  // One queue entry per checksum, none for what the server held at the start.
  final queued = store.rows.values.map((i) => i.checksum).toList();
  expect(
    queued.toSet().length,
    queued.length,
    reason: '$reason: one entry per checksum',
  );
  expect(queued.toSet().intersection(preloaded), isEmpty, reason: reason);
  expect(added, store.rows.length, reason: reason);
  // Nothing is left in flight or waiting once the faults stopped.
  for (final i in store.rows.values) {
    final badFile = unsupported.contains(i.checksum);
    if (badFile) {
      expect(
        i.status,
        UploadStatus.failed,
        reason: '$reason: refused file ${i.localId}',
      );
    } else if (i.status == UploadStatus.failed) {
      expect(
        i.attempts,
        policy.maxAttempts,
        reason: '$reason: a photo only fails for good after every attempt',
      );
    } else {
      expect(
        i.status,
        UploadStatus.done,
        reason: '$reason: photo ${i.localId} ${i.status.name}',
      );
      expect(server.byChecksum.containsKey(i.checksum), isTrue, reason: reason);
      expect(
        i.remoteId,
        server.byChecksum[i.checksum],
        reason: '$reason: the stored id is the server id',
      );
    }
  }
  // The server holds every good checksum once, and a photo was never sent for content it had.
  for (final c in checksums.where((c) => !unsupported.contains(c))) {
    final failedForGood = store.rows.values.any(
      (i) => i.checksum == c && i.status == UploadStatus.failed,
    );
    if (!failedForGood) {
      expect(
        server.byChecksum.containsKey(c),
        isTrue,
        reason: '$reason: $c missing on the server',
      );
    }
  }
  expect(
    server.creates,
    server.byChecksum.length - preloaded.length,
    reason: '$reason: created exactly what was not there',
  );
  expect(
    server.duplicateUploads,
    0,
    reason: '$reason: no upload for content the server already held',
  );
  for (final c in unsupported) {
    expect(server.byChecksum.containsKey(c), isFalse, reason: reason);
  }
}

void main() {
  test('random worlds with faults, kills and a flaky gate always converge without a duplicate upload', () async {
    for (var seed = 0; seed < 400; seed++) {
      await runWorld(seed);
    }
  });
}
