import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/background/upload_job.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/app_db.dart';
import 'package:stillferry/data/keep_store.dart';

import '../support/fakes.dart';
import '../support/world.dart';

/// Another key or address, backup switched off, and the network the person allows, on the real
/// controllers.
void main() {
  late World w;

  setUp(() async => w = await World.create());
  tearDown(() => w.close());

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 200));

  Future<AppController> started() async {
    final app = w.app();
    await app.start();
    await settle();
    return app;
  }

  Future<ConnectOutcome> connect(
    AppController app,
    String key, {
    String? url,
  }) => app.connect(url ?? w.server.url, key, allowUnencrypted: true);

  UploadItem sent(String checksum) => UploadItem(
    localId: 7,
    checksum: checksum,
    path: '/DCIM/7.jpg',
    name: '7.jpg',
    takenMs: 1,
    modifiedMs: 1,
    status: UploadStatus.done,
  );

  Future<List<String>> remembered() async => [
    for (final i in await SqliteUploadStore(w.db).items()) i.checksum,
  ];

  group('what was sent', () {
    test('is remembered with a new key for the same account', () async {
      await w.signedIn();
      await SqliteUploadStore(w.db).put(sent('gone-on-server'));
      expect((await connect(await started(), 'k2')).ok, isTrue);
      expect(await remembered(), ['gone-on-server']);
    });

    test('is remembered with a new address and the same key', () async {
      await w.settings.saveServer(
        ServerConfig(url: w.server.url, apiKey: 'k1'),
      );
      w.server.hidesUser = true;
      await SqliteUploadStore(w.db).put(sent('gone-on-server'));
      final other = w.server.url.replaceAll('127.0.0.1', 'localhost');
      expect((await connect(await started(), 'k1', url: other)).ok, isTrue);
      expect(await remembered(), ['gone-on-server']);
    });

    test('is forgotten for another account', () async {
      await w.signedIn();
      await SqliteUploadStore(w.db).put(sent('mine'));
      w.server.userId = 'u2';
      expect((await connect(await started(), 'k2')).ok, isTrue);
      expect(await remembered(), isEmpty);
    });
  });

  group('a key without user.read', () {
    Future<void> unnamed() async {
      w.server.hidesUser = true;
      await w.settings.saveServer(
        ServerConfig(url: w.server.url, apiKey: 'k1'),
      );
      await w.settings.setFlag(SettingKeys.backupOn, true);
    }

    test('a new address with the same key leaves backup on', () async {
      await unnamed();
      final app = await started();
      final other = w.server.url.replaceAll('127.0.0.1', 'localhost');
      final outcome = await connect(app, 'k1', url: other);
      expect(outcome.backupTurnedOff, isFalse);
      expect(app.backupOn, isTrue);
    });

    test('a new key that shows the kept albums leaves backup on', () async {
      await unnamed();
      await w.keptAlbum('A', ['aa']);
      final app = await started();
      final outcome = await connect(app, 'k2');
      expect(outcome.ok, isTrue);
      expect(outcome.backupTurnedOff, isFalse);
      expect(app.backupOn, isTrue);
    });

    test('a new key that proves nothing turns backup off', () async {
      await unnamed();
      final app = await started();
      final outcome = await connect(app, 'k2');
      expect(outcome.backupTurnedOff, isTrue);
      expect(app.backupOn, isFalse);
    });
  });

  test('Check now says what came of it', () async {
    await w.signedIn();
    await w.keptAlbum('A', ['aa']);
    final keep = await w.keep(await started());
    expect(await keep.checkNow(), 'Checked with your server.');
    w.phone.lockTaken = true;
    expect(await keep.checkNow(), contains('A download is running'));
    w.phone.lockTaken = false;
    w.server.status = 503;
    expect(await keep.checkNow(), 'Your server is not reachable.');
  });

  test('a row that is gone is not written back', () async {
    await w.signedIn();
    await w.keptAlbum('A', ['aa']);
    final store = SqliteKeepStore(w.db);
    final row = (await store.files()).single;
    expect(await store.updateFile(row.copyWith(state: KeptState.lost)), isTrue);
    expect((await store.files()).single.state, KeptState.lost);
    await store.deleteFile(row.checksum);
    expect(await store.updateFile(row), isFalse);
    expect(await store.files(), isEmpty);
  });

  test('turning backup off ends an upload that is running', () async {
    await w.signedIn(backup: true);
    await w.settings.setFlag(SettingKeys.wifiOnly, false);
    final remote = FakeServer();
    final engine = engineFor(
      w.db,
      FakeApi(remote, FixedPlan(Fault.none)),
      w.settings,
      () => 1,
      onSettled: (_) => w.settings.setFlag(SettingKeys.backupOn, false),
      media: w.media,
    );
    await engine.enqueue([
      localAsset(1, checksum: 'one'),
      localAsset(2, checksum: 'two'),
    ], {});
    await engine.run();
    expect(remote.creates, 1);
  });

  test('a run that broke does not speak of backup when it is off', () async {
    await w.signedIn();
    w.phone.failOn = 'stopPressed';
    final end = await w.longRun();
    expect(end.title, isNot(contains('Backup')));
  });

  test('on mobile data with Wi-Fi only the card says it waits', () async {
    await w.signedIn(backup: true);
    await w.photo(1, 'one');
    w.phone.metered = true;
    final app = await started();
    w.work.calls.clear();
    await app.backUpNow();
    await settle();
    expect(app.status.headline, 'Waiting for Wi-Fi');
    expect(w.work.calls, contains('once stillferry-sync-now'));
  });

  test('Wi-Fi only changed after backup is off starts no run', () async {
    await w.signedIn(backup: true);
    w.phone.backlog = 'running';
    final app = await started();
    await app.setBackupOn(false);
    w.phone.calls.clear();
    await app.setWifiOnly(false);
    expect(w.phone.runsStarted, 0);
  });
}
