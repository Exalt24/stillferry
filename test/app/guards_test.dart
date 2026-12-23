import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/background/backlog_run.dart';
import 'package:stillferry/background/keep_run.dart';
import 'package:stillferry/background/upload_job.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/app_db.dart';

import '../support/fakes.dart';
import '../support/world.dart';

/// One guard each: the hold reasons, what the last notification says, and what may start a run.
void main() {
  group('the last notification', () {
    BacklogResult of({
      List<KeptFile> files = const <KeptFile>[],
      Set<String> held = const <String>{},
    }) => downloadsResult(
      KeepReport(),
      hold: Hold.none,
      albums: [KeptAlbum(id: 'A', name: 'A', folder: 'A', held: held)],
      files: files,
    )!;

    KeptFile file(KeptState state) => KeptFile(
      checksum: 'aa',
      assetId: 'a',
      name: 'a.jpg',
      mime: 'image/jpeg',
      takenMs: 1,
      size: 1,
      folder: 'A',
      state: state,
    );

    test('names what is not on the phone', () {
      expect(of(held: {'x'}).title, 'Your answer is needed');
      expect(
        of(files: [file(KeptState.lost)]).title,
        'Some items are not on this phone',
      );
      expect(
        of(files: [file(KeptState.capped)]).title,
        'Storage limit reached',
      );
      expect(of(files: [file(KeptState.done)]).ok, isTrue);
    });

    test('a finished backup gives way to a download problem', () {
      const sent = BacklogResult('Backup finished', 'Sent.', ok: true);
      const short = BacklogResult('Storage limit reached', 'Left out.');
      expect(bothResults(sent, short).title, 'Storage limit reached');
      const fine = BacklogResult('Albums up to date', 'All here.', ok: true);
      expect(bothResults(sent, fine).title, 'Backup finished');
    });

    test('a file moved while the run was going is looked for', () async {
      final store = MemStore();
      final server = FakeServer();
      final engine = UploadEngine(
        store: store,
        api: FakeApi(server, FixedPlan(Fault.none)),
        nowMs: () => 1000,
      );
      var looked = 0;
      await store.put(
        const UploadItem(
          localId: 1,
          checksum: 'c1',
          path: '/gone.jpg',
          name: 'gone.jpg',
          takenMs: 1,
          modifiedMs: 1,
          status: UploadStatus.failed,
        ),
      );
      final run = BacklogRun(
        prepare: () async => looked++,
        ping: () async {},
        engine: engine,
        nowMs: () => 1000,
        report: (_, _, _) {},
      );
      await run.run();
      expect(looked, 2);
    });
  });

  group('the queue', () {
    test('a row moves to the copy the start date takes in', () async {
      final store = MemStore();
      final engine = UploadEngine(
        store: store,
        api: FakeApi(FakeServer(), FixedPlan(Fault.none)),
        nowMs: () => 1000,
        cutoffMs: () async => 500,
      );
      LocalAsset at(int id, int taken) => LocalAsset(
        id: id,
        name: '$id.jpg',
        takenMs: taken,
        modifiedMs: 1,
        size: 1,
        width: 1,
        height: 1,
        mime: 'image/jpeg',
        path: '/$id.jpg',
        checksum: 'c1',
      );
      await engine.enqueue([at(1, 900)], {});
      await engine.enqueue([at(2, 100), at(3, 900)], {});
      expect(store.rows.keys, [3]);
    });
  });

  group('on the real controllers', () {
    late World w;

    setUp(() async => w = await World.create());
    tearDown(() => w.close());

    Future<AppController> started() async {
      final app = w.app();
      await app.start();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return app;
    }

    test('each hold on uploads is named', () async {
      await w.signedIn(backup: true);
      final gate = PauseGate(w.settings, w.media);
      expect(await gate.hold(), Hold.none);
      w.phone.stopUploads = true;
      expect(await gate.hold(), Hold.stopped);
      w.phone.stopUploads = false;
      await w.settings.setFlag(SettingKeys.backupStopped, true);
      expect(await gate.hold(), Hold.stopped);
      await w.settings.setFlag(SettingKeys.paused, true);
      expect(await gate.hold(), Hold.paused);
    });

    test('off the charger is its own hold on downloads', () async {
      await w.signedIn();
      await w.settings.setFlag(SettingKeys.chargingOnly, true);
      w.phone.charging = false;
      expect(await KeepGate(w.settings, w.media).hold(), Hold.charger);
    });

    test('the card shows a Stop and Back up now lifts it', () async {
      await w.signedIn(backup: true);
      await w.photo(1, 'one');
      await w.settings.setFlag(SettingKeys.wifiOnly, false);
      final app = await started();
      await app.stopBackup();
      expect(app.stopped, isTrue);
      expect(app.status.headline, 'Backup stopped');
      expect(await w.settings.flag(SettingKeys.backupStopped), isTrue);
      await app.backUpNow();
      expect(app.stopped, isFalse);
      expect(await w.settings.flag(SettingKeys.backupStopped), isFalse);
    });

    test('mobile data allowed starts what waited', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa'], state: KeptState.waiting);
      w.phone.metered = true;
      final app = await started();
      w.phone.calls.clear();
      await app.setWifiOnly(false);
      expect(w.phone.runsStarted, 1);
    });

    test('nothing due and nothing allowed start no run', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa']);
      final app = await started();
      w.phone.calls.clear();
      await app.continueDownloads();
      expect(w.phone.runsStarted, 0);
      await w.keptAlbum('B', ['bb'], state: KeptState.waiting);
      await w.settings.setFlag(SettingKeys.keepPaused, true);
      await app.continueDownloads();
      expect(w.phone.runsStarted, 0);
      expect(w.work.calls, isNot(contains('once stillferry-resume')));
    });

    test('a given up file does not count as a failure once gone', () async {
      await w.signedIn(backup: true);
      await w.settings.setFlag(SettingKeys.paused, true);
      await SqliteUploadStore(w.db).put(
        const UploadItem(
          localId: 9,
          checksum: 'cc',
          path: '/gone.jpg',
          name: 'gone.jpg',
          takenMs: 1,
          modifiedMs: 1,
          status: UploadStatus.failed,
        ),
      );
      final app = await started();
      expect(app.counts.failed, 0);
    });

    test('turning backup off writes down that a range was chosen', () async {
      await w.signedIn(backup: true);
      final app = await started();
      await app.setBackupOn(false);
      expect(app.rangeChosen, isTrue);
      expect(await w.settings.flag(SettingKeys.rangeChosen), isTrue);
    });
  });
}
