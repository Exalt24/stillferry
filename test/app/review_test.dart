import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/background/upload_job.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/app_db.dart';

import '../support/world.dart';

/// The long run's last words, Stop and pause, and what starts a run, on the real controllers.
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

  Future<List<String>> queue() async => [
    for (final i in await SqliteUploadStore(w.db).items())
      '${i.status.name} ${i.attempts}',
  ];

  Future<ConnectOutcome> connect(AppController app, String key) =>
      app.connect(w.server.url, key, allowUnencrypted: true);

  group('backup and the account', () {
    test('signing out turns backup off', () async {
      await w.signedIn(backup: true);
      final app = await started();
      await app.signOut();
      expect(app.backupOn, isFalse);
      expect(await w.settings.flag(SettingKeys.backupOn), isFalse);
    });

    test(
      'another account starts with backup off and needs no upload right',
      () async {
        await w.signedIn(backup: true);
        await w.photo(1, 'one');
        final app = await started();
        w.server
          ..userId = 'u2'
          ..permissions = [...AppController.keepPermissions];
        w.phone.calls.clear();
        final outcome = await connect(app, 'k2');
        expect(outcome.error, isNull);
        await settle();
        expect(app.backupOn, isFalse);
        expect(await w.settings.flag(SettingKeys.backupOn), isFalse);
        expect(w.phone.runsStarted, 0);
      },
    );

    test('a new key for the same account leaves backup on', () async {
      await w.signedIn(backup: true);
      final app = await started();
      expect((await connect(app, 'k2')).ok, isTrue);
      expect(app.backupOn, isTrue);
    });
  });

  group('what the long run says at its end', () {
    test('off the charger it waits for the charger', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa'], state: KeptState.waiting);
      await w.settings.setFlag(SettingKeys.chargingOnly, true);
      w.phone.charging = false;
      final end = await w.longRun();
      expect(end.title, 'Waiting for the charger');
    });

    test('off Wi-Fi the uploads wait for Wi-Fi, not paused', () async {
      await w.signedIn(backup: true);
      await w.photo(1, 'one');
      w.phone.metered = true;
      final end = await w.longRun();
      expect(end.title, 'Waiting for Wi-Fi');
      expect(end.text, isNot(contains('paused')));
    });

    test('a server that does not answer is not albums up to date', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa']);
      w.server.status = 503;
      final end = await w.longRun();
      expect(end.title, 'Waiting for the server');
    });

    test('a download that failed earlier is not albums up to date', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa'], state: KeptState.failed);
      final end = await w.longRun();
      expect(end.title, isNot('Albums up to date'));
      expect(end.text, contains('1 item'));
    });

    test('an album that is gone is not albums up to date', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa']);
      w.server.status = 400;
      final end = await w.longRun();
      expect(end.title, isNot('Albums up to date'));
    });

    test('nothing is claimed while another job holds the albums', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa']);
      w.phone.lockTaken = true;
      final run = w.longRun();
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(w.notices, isEmpty);
      w.phone.lockTaken = false;
      expect((await run).title, 'Albums up to date');
    });

    test('a good backup does not hide a failed download', () async {
      await w.signedIn(backup: true);
      await w.keptAlbum('A', ['aa'], state: KeptState.failed);
      final end = await w.longRun();
      expect(end.title, isNot('Backup finished'));
      expect(end.text, contains('could not be downloaded'));
    });

    test('albums on the phone and nothing wrong is up to date', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa']);
      expect((await w.longRun()).title, 'Albums up to date');
    });
  });

  group('Stop and pause', () {
    Future<void> queued() async {
      await w.signedIn(backup: true);
      await w.photo(1, 'one');
      await w.settings.setFlag(SettingKeys.wifiOnly, false);
    }

    test(
      'after the notification Stop the periodic job sends nothing',
      () async {
        await queued();
        w.phone
          ..stopUploads = true
          ..stopDownloads = true;
        await runUploadJob(database: w.db, media: w.media);
        expect(await queue(), ['pending 0']);
      },
    );

    test('after the notification Stop opening the app starts no run', () async {
      await queued();
      w.phone
        ..stopUploads = true
        ..stopDownloads = true;
      await started();
      expect(w.phone.runsStarted, 0);
    });

    test('after Stop on the card the periodic job sends nothing', () async {
      await queued();
      final app = await started();
      await app.stopBackup();
      await runUploadJob(database: w.db, media: w.media);
      expect(await queue(), ['pending 0']);
    });

    test('Back up now lifts the Stop', () async {
      await queued();
      w.phone.stopUploads = true;
      final app = await started();
      await app.backUpNow();
      expect(w.phone.stopUploads, isFalse);
      expect(w.phone.runsStarted, 1);
    });

    for (final stop in ['pause', 'Stop']) {
      test('$stop on uploads leaves downloads going', () async {
        await queued();
        await w.keptAlbum('A', ['aa'], state: KeptState.waiting);
        final app = await started();
        w.phone
          ..calls.clear()
          ..backlog = 'running';
        stop == 'pause' ? await app.setPaused(true) : await app.stopBackup();
        final at = w.phone.names.indexOf('stopBacklog');
        expect(at, isNonNegative);
        expect(w.phone.names.skip(at), contains('startBacklog'));
      });
    }

    test('a new key leaves uploads paused', () async {
      await queued();
      await w.settings.setFlag(SettingKeys.paused, true);
      final app = await started();
      expect((await connect(app, 'k2')).ok, isTrue);
      expect(app.paused, isTrue);
      expect(await w.settings.flag(SettingKeys.paused), isTrue);
      expect(w.phone.runsStarted, 0);
    });

    test('Download again leaves downloads paused', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa'], state: KeptState.failed);
      await w.settings.setFlag(SettingKeys.keepPaused, true);
      final keep = await w.keep(await started());
      await keep.downloadAgain('A');
      expect(await w.settings.flag(SettingKeys.keepPaused), isTrue);
      expect(w.phone.runsStarted, 0);
    });
  });

  group('what starts a run', () {
    test('reopening with everything on the phone starts none', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa']);
      final keep = await w.keep(await started());
      w.phone.calls.clear();
      await keep.resume();
      expect(w.phone.runsStarted, 0);
    });

    test('reopening off Wi-Fi with files waiting starts none', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa'], state: KeptState.waiting);
      w.phone.metered = true;
      final keep = await w.keep(await started());
      w.phone.calls.clear();
      await keep.resume();
      expect(w.phone.runsStarted, 0);
      expect(w.work.calls, contains('once stillferry-resume'));
    });

    test('reopening with files waiting starts one', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa'], state: KeptState.waiting);
      final keep = await w.keep(await started());
      w.phone.calls.clear();
      await keep.resume();
      expect(w.phone.runsStarted, 1);
    });

    test('opening with backup on but off Wi-Fi starts none', () async {
      await w.signedIn(backup: true);
      await w.photo(1, 'one');
      w.phone.metered = true;
      await started();
      expect(w.phone.runsStarted, 0);
    });

    test('opening with only a given up file starts none', () async {
      await w.signedIn(backup: true);
      await w.photo(1, 'one');
      await w.settings.setFlag(SettingKeys.wifiOnly, false);
      final app = await started();
      final store = SqliteUploadStore(w.db);
      await prepareRow(app);
      final row = (await store.items()).single;
      await store.put(row.copyWith(status: UploadStatus.failed));
      w.phone.calls.clear();
      await started();
      expect(w.phone.runsStarted, 0);
    });

    test('turning Wi-Fi only off starts the waiting downloads', () async {
      await w.signedIn();
      await w.keptAlbum('A', ['aa'], state: KeptState.waiting);
      w.phone.metered = true;
      final app = await started();
      w.phone.calls.clear();
      await app.setWifiOnly(false);
      expect(w.phone.runsStarted, 1);
    });
  });

  test('a changed key reloads the albums', () async {
    await w.signedIn();
    w.server.albums['A'] = ['aa'];
    final app = await started();
    final keep = await w.keep(app);
    w.server.status = 401;
    await keep.start();
    expect(keep.albumsError, isNotNull);
    w.server.status = null;
    expect((await connect(app, 'k2')).ok, isTrue);
    await settle();
    expect(keep.albumsError, isNull);
    expect(keep.albums, hasLength(1));
  });
}

/// Puts the phone's one photo in the queue the way a run does.
Future<void> prepareRow(AppController app) async {
  final store = SqliteUploadStore(app.db);
  if ((await store.items()).isNotEmpty) return;
  final a = (await app.db.backupAssets()).single;
  await store.put(
    UploadItem(
      localId: a.id,
      checksum: a.checksum!,
      path: a.path,
      name: a.name,
      takenMs: a.takenMs,
      modifiedMs: a.modifiedMs,
    ),
  );
}
