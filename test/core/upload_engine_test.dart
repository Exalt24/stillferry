import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';

class ScriptedApi implements ImmichApi {
  ScriptedApi({this.onCheck, this.onUpload});

  Future<List<CheckVerdict>> Function(List<CheckRequest>)? onCheck;
  Future<UploadOutcome> Function(UploadRequest)? onUpload;
  final List<List<int>> checks = <List<int>>[];
  final List<int> uploads = <int>[];

  @override
  Future<List<CheckVerdict>> checkBulk(List<CheckRequest> r) async {
    checks.add([for (final x in r) x.id]);
    return onCheck != null
        ? onCheck!(r)
        : [for (final x in r) CheckVerdict(id: x.id, accept: true)];
  }

  @override
  Future<UploadOutcome> upload(
    UploadRequest r, {
    Future<void> Function(String? url)? onUploadUrl,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  }) async {
    uploads.add(r.localId);
    return onUpload != null
        ? onUpload!(r)
        : UploadOutcome(remoteId: 'srv${r.localId}', duplicate: false);
  }
}

class ToggleGate implements RunGate {
  bool open = true;
  int calls = 0;

  @override
  Future<bool> allowed() async {
    calls++;
    return open;
  }
}

UploadEngine engineOf(
  MemStore store,
  ImmichApi api,
  FakeClock clock, {
  RunGate? gate,
  int batch = 50,
  RetryPolicy? policy,
}) => UploadEngine(
  store: store,
  api: api,
  nowMs: clock.call,
  gate: gate ?? const AlwaysAllowed(),
  batchSize: batch,
  policy: policy ?? const RetryPolicy(),
);

void main() {
  group('RetryPolicy', () {
    const p = RetryPolicy(baseMs: 1000, capMs: 10000, maxAttempts: 5);

    test('doubles with each failure and stops at the cap', () {
      expect(
        [for (var a = 1; a <= 6; a++) p.backoffMs(a)],
        [1000, 2000, 4000, 8000, 10000, 10000],
      );
    });

    test('is never below the base or above the cap, and never shrinks', () {
      var last = 0;
      for (var a = 1; a < 80; a++) {
        final w = const RetryPolicy().backoffMs(a);
        expect(w >= 30000 && w <= 3600000, isTrue);
        expect(w >= last, isTrue);
        last = w;
      }
    });
  });

  group('enqueue', () {
    test(
      'queues only photos with a checksum the server lacks, once per checksum',
      () async {
        final store = MemStore();
        final e = engineOf(store, ScriptedApi(), FakeClock());
        final added = await e.enqueue(
          [
            localAsset(1, checksum: 'aa'),
            localAsset(2, checksum: 'bb'),
            localAsset(3, checksum: 'aa'), // same content as 1
            localAsset(4), // not hashed yet
            localAsset(5, checksum: 'on-server'),
          ],
          {'on-server'},
        );
        expect(added, 2);
        expect(store.rows.keys.toSet(), {1, 2});
        expect(
          await e.enqueue([
            localAsset(1, checksum: 'aa'),
            localAsset(6, checksum: 'cc'),
          ], {}),
          1,
        );
      },
    );
  });

  group('run', () {
    test(
      'uploads what the server wants and settles what it already holds',
      () async {
        final store = MemStore();
        final clock = FakeClock();
        final api = ScriptedApi(
          onCheck: (r) async => [
            for (final x in r)
              x.id == 2
                  ? CheckVerdict(id: 2, accept: false, remoteId: 'old2')
                  : CheckVerdict(id: x.id, accept: true),
          ],
        );
        final e = engineOf(store, api, clock);
        await e.enqueue([
          for (var i = 1; i <= 3; i++) localAsset(i, checksum: 'c$i'),
        ], {});
        final report = await e.run();
        expect(api.uploads.toSet(), {1, 3});
        expect(store.rows[2]!.status, UploadStatus.done);
        expect(store.rows[2]!.duplicate, isTrue);
        expect(store.rows[2]!.remoteId, 'old2');
        expect(
          store.rows.values.every((i) => i.status == UploadStatus.done),
          isTrue,
        );
        expect(report.uploaded, 2);
        expect(report.duplicates, 1);
        expect(report.moreWork, isFalse);
      },
    );

    test(
      'sends newest photos first and checks in batches of the given size',
      () async {
        final store = MemStore();
        final api = ScriptedApi();
        final e = engineOf(store, api, FakeClock(), batch: 2);
        await e.enqueue([
          localAsset(1, checksum: 'c1', takenMs: 100),
          localAsset(2, checksum: 'c2', takenMs: 300),
          localAsset(3, checksum: 'c3', takenMs: 200),
        ], {});
        await e.run();
        expect(api.checks.map((c) => c.length), [2, 1]);
        expect(api.uploads, [2, 3, 1]);
      },
    );

    test('a network failure waits with backoff and costs an attempt, then succeeds later', () async {
      final store = MemStore();
      final clock = FakeClock();
      var fail = true;
      final api = ScriptedApi(
        onUpload: (r) async {
          if (fail) throw const ApiException(ApiFailure.network, 'reset');
          return UploadOutcome(remoteId: 'ok', duplicate: false);
        },
      );
      final e = engineOf(store, api, clock);
      await e.enqueue([localAsset(1, checksum: 'c1')], {});
      final t0 = clock.now;
      final first = await e.run();
      final row = store.rows[1]!;
      expect(row.status, UploadStatus.retryWait);
      expect(row.attempts, 1);
      expect(row.nextAttemptMs, t0 + 30000);
      expect(first.moreWork, isTrue);
      expect(first.nextDueMs, t0 + 30000);
      // not due yet: nothing happens
      clock.now = t0 + 29999;
      final early = await e.run();
      expect(early.checked, 0);
      expect(store.rows[1]!.attempts, 1);
      // second failure doubles the wait
      clock.now = t0 + 30000;
      await e.run();
      expect(store.rows[1]!.attempts, 2);
      expect(store.rows[1]!.nextAttemptMs, t0 + 30000 + 60000);
      fail = false;
      clock.now = t0 + 100000;
      await e.run();
      expect(store.rows[1]!.status, UploadStatus.done);
      expect(store.rows[1]!.lastError, isNull);
    });

    test('a rejected photo fails for good on the first try', () async {
      final store = MemStore();
      final api = ScriptedApi(
        onUpload: (r) async =>
            throw const ApiException(ApiFailure.rejected, 'unsupported', 415),
      );
      final e = engineOf(store, api, FakeClock());
      await e.enqueue([localAsset(1, checksum: 'c1')], {});
      final report = await e.run();
      expect(store.rows[1]!.status, UploadStatus.failed);
      expect(store.rows[1]!.attempts, 0);
      expect(report.failed, 1);
      expect(report.moreWork, isFalse);
    });

    test('gives up after the maximum number of attempts', () async {
      final store = MemStore();
      final clock = FakeClock();
      final api = ScriptedApi(
        onUpload: (r) async =>
            throw const ApiException(ApiFailure.server, 'x', 500),
      );
      const policy = RetryPolicy(baseMs: 10, capMs: 100, maxAttempts: 3);
      final e = engineOf(store, api, clock, policy: policy);
      await e.enqueue([localAsset(1, checksum: 'c1')], {});
      for (var i = 0; i < 6; i++) {
        await e.run();
        clock.now += 1000;
      }
      expect(store.rows[1]!.status, UploadStatus.failed);
      expect(store.rows[1]!.attempts, 3);
      expect(api.uploads.length, 3);
    });

    test('a refused key stops the run and charges no attempt', () async {
      final store = MemStore();
      final api = ScriptedApi(
        onUpload: (r) async =>
            throw const ApiException(ApiFailure.auth, 'no', 401),
      );
      final e = engineOf(store, api, FakeClock());
      await e.enqueue([
        for (var i = 1; i <= 3; i++) localAsset(i, checksum: 'c$i'),
      ], {});
      final report = await e.run();
      expect(report.block, RunBlock.auth);
      expect(report.moreWork, isTrue);
      expect(api.uploads.length, 1);
      expect(
        store.rows.values.every(
          (i) => i.status == UploadStatus.pending && i.attempts == 0,
        ),
        isTrue,
      );
    });

    test(
      'a refused key on the check call also stops the run without a charge',
      () async {
        final store = MemStore();
        final api = ScriptedApi(
          onCheck: (r) async =>
              throw const ApiException(ApiFailure.auth, 'no', 401),
        );
        final e = engineOf(store, api, FakeClock());
        await e.enqueue([localAsset(1, checksum: 'c1')], {});
        final report = await e.run();
        expect(report.block, RunBlock.auth);
        expect(store.rows[1]!.attempts, 0);
        expect(api.uploads, isEmpty);
      },
    );

    test('a failed check puts the whole batch to wait', () async {
      final store = MemStore();
      final api = ScriptedApi(
        onCheck: (r) async =>
            throw const ApiException(ApiFailure.timeout, 'slow'),
      );
      final e = engineOf(store, api, FakeClock());
      await e.enqueue([
        for (var i = 1; i <= 3; i++) localAsset(i, checksum: 'c$i'),
      ], {});
      final report = await e.run();
      expect(
        store.rows.values.every(
          (i) => i.status == UploadStatus.retryWait && i.attempts == 1,
        ),
        isTrue,
      );
      expect(report.retried, 3);
      expect(api.uploads, isEmpty);
    });

    test('a verdict that is missing for a photo counts as a failure of that photo only', () async {
      final store = MemStore();
      final api = ScriptedApi(
        onCheck: (r) async => [CheckVerdict(id: r.first.id, accept: true)],
      );
      final e = engineOf(store, api, FakeClock());
      await e.enqueue([
        localAsset(1, checksum: 'c1', takenMs: 2),
        localAsset(2, checksum: 'c2', takenMs: 1),
      ], {});
      await e.run();
      expect(store.rows[1]!.status, UploadStatus.done);
      expect(store.rows[2]!.status, UploadStatus.retryWait);
    });

    test('a closed gate stops the run before anything is sent and keeps the photos pending', () async {
      final store = MemStore();
      final api = ScriptedApi();
      final gate = ToggleGate()..open = false;
      final e = engineOf(store, api, FakeClock(), gate: gate);
      await e.enqueue([localAsset(1, checksum: 'c1')], {});
      final report = await e.run();
      expect(report.block, RunBlock.gate);
      expect(report.moreWork, isTrue);
      expect(api.checks, isEmpty);
      expect(store.rows[1]!.status, UploadStatus.pending);
    });

    test(
      'a gate that closes between photos stops after the current one',
      () async {
        final store = MemStore();
        final gate = ToggleGate();
        final api = ScriptedApi(
          onUpload: (r) async {
            gate.open = false;
            return UploadOutcome(remoteId: 'x', duplicate: false);
          },
        );
        final e = engineOf(store, api, FakeClock(), gate: gate);
        await e.enqueue([
          for (var i = 1; i <= 3; i++) localAsset(i, checksum: 'c$i'),
        ], {});
        final report = await e.run();
        expect(api.uploads.length, 1);
        expect(report.block, RunBlock.gate);
        expect(
          store.rows.values
              .where((i) => i.status == UploadStatus.pending)
              .length,
          2,
        );
        expect(
          store.rows.values.where((i) => i.status == UploadStatus.inFlight),
          isEmpty,
        );
      },
    );

    test('the deadline stops the run and says more work is left', () async {
      final store = MemStore();
      final clock = FakeClock();
      final api = ScriptedApi(
        onUpload: (r) async {
          clock.now += 1000;
          return UploadOutcome(remoteId: 'x', duplicate: false);
        },
      );
      final e = engineOf(store, api, clock, batch: 1);
      await e.enqueue([
        for (var i = 1; i <= 5; i++) localAsset(i, checksum: 'c$i'),
      ], {});
      final report = await e.run(deadlineMs: clock.now + 2500);
      expect(api.uploads.length, lessThan(5));
      expect(report.moreWork, isTrue);
      expect(
        store.rows.values.where((i) => i.status == UploadStatus.done).length,
        api.uploads.length,
      );
    });

    test('reports settled photos through the callback', () async {
      final store = MemStore();
      final seen = <int>[];
      final api = ScriptedApi(
        onCheck: (r) async => [
          for (final x in r)
            CheckVerdict(
              id: x.id,
              accept: x.id != 1,
              remoteId: x.id == 1 ? 'had' : null,
            ),
        ],
      );
      final e = UploadEngine(
        store: store,
        api: api,
        nowMs: FakeClock().call,
        onSettled: (i) async => seen.add(i.localId),
      );
      await e.enqueue([
        localAsset(1, checksum: 'a'),
        localAsset(2, checksum: 'b'),
      ], {});
      await e.run();
      expect(seen.toSet(), {1, 2});
    });
  });

  group('after a kill', () {
    test(
      'recoverStale returns in-flight photos to pending and charges nothing',
      () async {
        final store = MemStore();
        final clock = FakeClock();
        final api = ScriptedApi(
          onUpload: (r) async => throw const ProcessKilled(),
        );
        final e = engineOf(store, api, clock);
        await e.enqueue([localAsset(1, checksum: 'c1')], {});
        await expectLater(e.run(), throwsA(isA<ProcessKilled>()));
        expect(store.rows[1]!.status, UploadStatus.inFlight);
        final fresh = engineOf(store, ScriptedApi(), clock);
        expect(await fresh.recoverStale(), 1);
        expect(store.rows[1]!.status, UploadStatus.pending);
        expect(store.rows[1]!.attempts, 0);
        final report = await fresh.run();
        expect(store.rows[1]!.status, UploadStatus.done);
        expect(report.uploaded, 1);
      },
    );

    test('recoverStale with a lease leaves a fresh lease alone', () async {
      final store = MemStore();
      final clock = FakeClock();
      final e = engineOf(
        store,
        ScriptedApi(onUpload: (r) async => throw const ProcessKilled()),
        clock,
      );
      await e.enqueue([localAsset(1, checksum: 'c1')], {});
      await expectLater(e.run(), throwsA(isA<ProcessKilled>()));
      expect(await e.recoverStale(leaseMs: 60000), 0);
      expect(store.rows[1]!.status, UploadStatus.inFlight);
      clock.now += 60000;
      expect(await e.recoverStale(leaseMs: 60000), 1);
    });

    test('a photo the server stored before the kill is settled by the check, never sent twice', () async {
      final store = MemStore();
      final clock = FakeClock();
      final server = FakeServer();
      final plan = FixedPlan(Fault.killAfterStore);
      final first = engineOf(store, FakeApi(server, plan), clock);
      await first.enqueue([localAsset(1, checksum: 'c1')], {});
      await expectLater(first.run(), throwsA(isA<ProcessKilled>()));
      expect(server.creates, 1);
      final second = engineOf(
        store,
        FakeApi(server, FixedPlan(Fault.none)),
        clock,
      );
      await second.recoverStale();
      await second.run();
      expect(server.uploadCalls, 1);
      expect(server.duplicateUploads, 0);
      expect(store.rows[1]!.status, UploadStatus.done);
      expect(store.rows[1]!.duplicate, isTrue);
    });
  });

  group('files that change or were given up', () {
    test('an edited file gets a new queue entry and is sent again', () async {
      final store = MemStore();
      final api = ScriptedApi();
      final e = engineOf(store, api, FakeClock());
      await e.enqueue([localAsset(1, checksum: 'aa')], {});
      await e.run();
      expect(await e.enqueue([localAsset(1, checksum: 'aa')], {}), 0);
      expect(await e.enqueue([localAsset(1, checksum: 'bb')], {}), 1);
      await e.run();
      expect(api.uploads, [1, 1]);
      expect(store.rows[1]!.checksum, 'bb');
    });

    test(
      'retryFailed puts only given up files back with fresh tries',
      () async {
        final store = MemStore();
        final api = ScriptedApi(
          onUpload: (r) async => r.localId == 1
              ? throw const ApiException(ApiFailure.rejected, 'no', 415)
              : const UploadOutcome(remoteId: 'x', duplicate: false),
        );
        final e = engineOf(store, api, FakeClock());
        await e.enqueue([
          localAsset(1, checksum: 'aa'),
          localAsset(2, checksum: 'bb'),
        ], {});
        await e.run();
        expect(await e.retryFailed(), 1);
        expect(store.rows[1]!.status, UploadStatus.pending);
        expect(store.rows[1]!.lastError, isNull);
        expect(store.rows[2]!.status, UploadStatus.done);
      },
    );
  });

  test('the address of a half sent file is kept for the next try', () async {
    final store = MemStore();
    final clock = FakeClock();
    final seen = <String?>[];
    final api = ResumeApi(seen);
    final e = engineOf(store, api, clock);
    await e.enqueue([localAsset(1, checksum: 'aa')], {});
    await e.run();
    expect(store.rows[1]!.uploadUrl, '/api/uploads/u1');
    clock.now += 60000;
    await e.run();
    expect(seen, [null, '/api/uploads/u1']);
    expect(store.rows[1]!.status, UploadStatus.done);
  });
}

class ResumeApi extends ScriptedApi {
  ResumeApi(this.seen);

  final List<String?> seen;

  @override
  Future<UploadOutcome> upload(
    UploadRequest r, {
    Future<void> Function(String? url)? onUploadUrl,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  }) async {
    seen.add(r.uploadUrl);
    if (r.uploadUrl == null) {
      await onUploadUrl!('/api/uploads/u1');
      throw const ApiException(ApiFailure.network, 'cut');
    }
    return const UploadOutcome(remoteId: 'done', duplicate: false);
  }
}
