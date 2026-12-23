import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/background/backlog_run.dart';
import 'package:stillferry/core/backup_status.dart';
import 'package:stillferry/core/since.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';

/// Files 1 to 5 are taken at 1000, 2000 ... 5000.
final files = [
  for (var i = 1; i <= 5; i++)
    localAsset(i, checksum: 'c$i', takenMs: i * 1000),
];

void main() {
  late MemStore store;
  late FakeServer server;
  late FakeClock clock;
  var from = 0;

  UploadEngine engine() => UploadEngine(
    store: store,
    api: FakeApi(server, FixedPlan(Fault.none)),
    nowMs: clock.call,
    cutoffMs: () async => from,
  );

  setUp(() {
    store = MemStore();
    server = FakeServer();
    clock = FakeClock();
    from = 0;
  });

  test('the chosen day survives storage and starts at local midnight', () {
    final day = DateTime(2026, 3, 1);
    expect(formatSinceDay(day), '2026-03-01');
    expect(parseSinceDay('2026-03-01'), day);
    expect(parseSinceDay(null), isNull);
    expect(parseSinceDay('soon'), isNull);
    expect(cutoffMsOf(day), day.millisecondsSinceEpoch);
    expect(cutoffMsOf(null), 0);
  });

  test('left out means older and not on the server', () {
    expect(countLeftOut(files, {}, 0), 0);
    expect(countLeftOut(files, {}, 3000), 2);
    expect(countLeftOut(files, {'c1'}, 3000), 1);
    expect(countLeftOut([localAsset(9, takenMs: 10)], {}, 3000), 1);
    expect(leftOutNote(0), '');
    expect(leftOutNote(1), ' 1 older file is left out.');
    expect(leftOutNote(2), ' 2 older files are left out.');
  });

  test(
    'only files from the date on are queued and sent, the day included',
    () async {
      from = 3000;
      final e = engine();
      expect(await e.enqueue(files, {}), 3);
      await e.run();
      expect(server.byChecksum.keys, unorderedEquals(['c3', 'c4', 'c5']));
    },
  );

  test(
    'rows queued before the date was set are not sent and do not count as work',
    () async {
      await engine().enqueue(files, {});
      from = 4000;
      final report = await engine().run();
      expect(server.byChecksum.keys, unorderedEquals(['c4', 'c5']));
      expect(report.moreWork, isFalse);
      expect(store.rows[1]!.status, UploadStatus.pending);
    },
  );

  test('a date set while a run is sending stops the older files', () async {
    final e = UploadEngine(
      store: store,
      api: FakeApi(server, FixedPlan(Fault.none)),
      nowMs: clock.call,
      cutoffMs: () async => from,
      onSettled: (_) async => from = 5000,
    );
    await e.enqueue(files, {});
    final report = await e.run();
    expect(server.byChecksum.keys, ['c5']);
    expect(report.moreWork, isFalse);
  });

  test('widening the range again sends what was left out', () async {
    from = 5000;
    await engine().enqueue(files, {});
    await engine().run();
    from = 0;
    await engine().enqueue(files, {});
    await engine().run();
    expect(server.byChecksum.length, 5);
  });

  test(
    'an old waiting copy does not hold back a newer one with the same content',
    () async {
      await engine().enqueue([
        localAsset(1, checksum: 'same', takenMs: 1000),
      ], {});
      from = 3000;
      await engine().enqueue([
        localAsset(2, checksum: 'same', takenMs: 4000),
      ], {});
      await engine().run();
      expect(server.byChecksum.keys, ['same']);
    },
  );

  test(
    'the newer copy is sent while the old one is still on the phone',
    () async {
      final old = localAsset(1, checksum: 'same', takenMs: 1000);
      await engine().enqueue([old], {});
      from = 3000;
      final copy = localAsset(2, checksum: 'same', takenMs: 4000);
      await engine().enqueue([old, copy], {});
      await engine().run();
      expect(server.byChecksum.keys, ['same']);
    },
  );

  test(
    'the backlog run counts only the chosen range and says what it left out',
    () async {
      await engine().enqueue(files, {});
      store.rows[1] = store.rows[1]!.copyWith(status: UploadStatus.failed);
      from = 3000;
      final e = engine();
      final lines = <String>[];
      late final BacklogRun run;
      run = BacklogRun(
        prepare: () => e.enqueue(files, {}),
        ping: () async {},
        engine: e,
        nowMs: clock.call,
        report: (text, done, total) => lines.add(text),
        leftOut: () async =>
            countLeftOut(files, server.byChecksum.keys.toSet(), from),
      );
      final result = await run.run();
      expect(lines.first, '0 of 3');
      expect(result.title, 'Backup finished');
      expect(result.text, endsWith(' 2 older files are left out.'));
    },
  );

  group('the card', () {
    BackupStatus card({
      int files = 3,
      int onServer = 3,
      int leftOut = 2,
      bool connected = true,
    }) => statusFor(
      BackupFacts(
        connected: connected,
        verified: true,
        files: files,
        onServer: onServer,
        since: 'Mar 1, 2026',
        leftOut: leftOut,
      ),
    );

    test('never claims all safe about left out files without saying so', () {
      final s = card();
      expect(s.safe, isFalse);
      expect(s.headline, 'All 3 files since Mar 1, 2026 on your server');
      expect(s.detail, 'Checked with your server. 2 older files are left out.');
      expect(s.showList, isTrue);
    });

    test('is all safe when nothing older is missing from the server', () {
      final s = card(leftOut: 0);
      expect(s.safe, isTrue);
      expect(s.showList, isFalse);
      expect(s.detail, 'Checked with your server.');
    });

    test('names the range and the left out files in every counting state', () {
      for (final f in const [
        BackupFacts(
          connected: true,
          files: 3,
          onServer: 1,
          since: 'X',
          leftOut: 2,
        ),
        BackupFacts(
          connected: true,
          files: 3,
          onServer: 1,
          since: 'X',
          leftOut: 2,
          running: true,
        ),
        BackupFacts(
          connected: true,
          files: 3,
          onServer: 1,
          since: 'X',
          leftOut: 2,
          waiting: true,
        ),
        BackupFacts(
          connected: true,
          files: 3,
          onServer: 1,
          since: 'X',
          leftOut: 2,
          paused: true,
        ),
        BackupFacts(
          connected: true,
          files: 3,
          onServer: 1,
          since: 'X',
          leftOut: 2,
          unreachable: true,
        ),
        BackupFacts(
          connected: true,
          files: 3,
          onServer: 3,
          since: 'X',
          leftOut: 2,
        ),
        BackupFacts(files: 3, since: 'X', leftOut: 2),
      ]) {
        final s = statusFor(f);
        expect('${s.headline} ${s.detail}', contains('since X'));
        expect(s.detail, contains('2 older files are left out.'));
        expect(s.safe, isFalse);
      }
    });

    test('with nothing that new it does not say the phone is empty', () {
      final left = card(files: 0, onServer: 0);
      expect(left.headline, 'Nothing to back up since Mar 1, 2026');
      expect(left.detail, '2 older files are left out.');
      expect(left.safe, isFalse);
      expect(
        card(files: 0, onServer: 0, leftOut: 0).detail,
        'No photos or videos on this phone are that new.',
      );
    });
  });

  test('a left out file gives the date as its reason', () {
    expect(
      reasonFor(hashed: false, trashed: false, leftOutBefore: 'Mar 1, 2026'),
      'Left out: taken before Mar 1, 2026',
    );
  });
}
