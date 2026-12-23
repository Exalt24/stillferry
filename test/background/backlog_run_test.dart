import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/background/backlog_run.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';

/// Engine, stand-in server and clock wired into one run. Waiting moves the clock.
class World {
  World({this.files = 5, FaultPlan? plan, Set<String>? unsupported}) {
    api = FakeApi(
      server,
      plan ?? FixedPlan(Fault.none),
      unsupported: unsupported,
    );
    late final BacklogRun r;
    engine = UploadEngine(
      store: store,
      api: api,
      nowMs: clock.call,
      onSettled: (_) => r.settled(),
    );
    r = BacklogRun(
      prepare: () => engine.enqueue([
        for (var i = 1; i <= files; i++) localAsset(i, checksum: 'c$i'),
      ], <String>{}),
      ping: () async {
        final e = pingError?.call();
        if (e != null) throw e;
      },
      engine: engine,
      nowMs: clock.call,
      report: (text, done, total) => lines.add(text),
      wait: (d) async {
        waits.add(d);
        clock.now += d.inMilliseconds;
      },
      maxUnreachable: 3,
    );
    run = r;
  }

  final int files;
  final MemStore store = MemStore();
  final FakeServer server = FakeServer();
  final FakeClock clock = FakeClock();
  late final FakeApi api;
  late final UploadEngine engine;
  late final BacklogRun run;
  final List<String> lines = <String>[];
  final List<Duration> waits = <Duration>[];
  ApiException? Function()? pingError;
}

void main() {
  test('sends everything and says how many', () async {
    final w = World();
    final r = await w.run.run();
    expect(r.title, 'Backup finished');
    expect(r.text, '5 files are now on your server.');
    expect(w.server.creates, 5);
    expect(w.lines.last, '5 of 5');
  });

  test('an unreachable server is waited for without spending tries', () async {
    final w = World();
    var down = 2;
    w.pingError = () =>
        down-- > 0 ? const ApiException(ApiFailure.network) : null;
    final r = await w.run.run();
    expect(r.title, 'Backup finished');
    expect(w.waits.take(2), everyElement(const Duration(seconds: 30)));
    expect(w.store.rows.values.every((i) => i.attempts == 0), isTrue);
  });

  test('it gives up on a server that never answers', () async {
    final w = World()..pingError = () => const ApiException(ApiFailure.timeout);
    final r = await w.run.run();
    expect(r.title, 'Backup stopped');
    expect(w.waits.length, 3);
    expect(w.server.uploadCalls, 0);
  });

  test('a refused key stops at once', () async {
    final w = World()
      ..pingError = () => const ApiException(ApiFailure.auth, '', 401);
    final r = await w.run.run();
    expect(r.keyRefused, isTrue);
    expect(w.waits, isEmpty);
  });

  test('a file the server refuses is reported, the rest still go', () async {
    final w = World(unsupported: {'c2'});
    final r = await w.run.run();
    expect(r.title, 'Backup finished with problems');
    expect(r.text, startsWith('1 file is not on your server'));
    expect(w.server.creates, 4);
  });

  test(
    'timeouts are retried after the backoff until the tries run out',
    () async {
      final w = World(files: 1, plan: FixedPlan(Fault.failBefore));
      final r = await w.run.run();
      expect(r.title, 'Backup finished with problems');
      expect(w.store.rows[1]!.status, UploadStatus.failed);
      expect(w.waits, isNotEmpty);
      expect(w.waits.every((d) => d <= const Duration(minutes: 5)), isTrue);
    },
  );
}
