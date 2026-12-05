import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/data/app_db.dart';
import 'package:stillferry_media/stillferry_media.dart';

/// The screen and the WorkManager job each open the database and close their own handle. Closing
/// one must leave the other usable: with sqflite's default single instance it did not, and the
/// screen threw database_closed the moment a background run ended.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('closing one connection leaves the other open', (tester) async {
    final path = p.join(await getDatabasesPath(), 'connections_test.db');
    await deleteDatabase(path);
    final screen = await AppDb.open(path: path);
    final job = await AppDb.open(path: path);
    await job.putSetting('probe', 'written by the job');
    await job.close();

    expect(await screen.setting('probe'), 'written by the job');
    expect(await screen.queueCounts(), isEmpty);
    await screen.close();
    await deleteDatabase(path);
  });

  testWidgets('two scans running at once do not delete each other photos', (
    tester,
  ) async {
    final path = p.join(await getDatabasesPath(), 'scans_test.db');
    await deleteDatabase(path);
    final screen = await AppDb.open(path: path);
    final job = await AppDb.open(path: path);
    List<MediaItem> page(int from, int to) => <MediaItem>[
      for (var i = from; i < to; i++)
        MediaItem(
          id: i,
          name: 'p$i.jpg',
          takenMs: i * 1000,
          modifiedMs: i * 1000,
          size: 10,
          width: 4,
          height: 3,
          mime: 'image/jpeg',
          path: '/sdcard/DCIM/p$i.jpg',
        ),
    ];
    // The screen's scan has the earlier generation and finishes last, as it did on the emulator.
    await screen.upsertScanned(page(0, 100), 1);
    await job.upsertScanned(page(0, 100), 2);
    await job.upsertScanned(page(100, 200), 2);
    await screen.upsertScanned(page(100, 200), 1);
    await job.dropUnseen(2);
    await screen.dropUnseen(1);
    expect((await screen.localAssets()).length, 200);
    // A photo no scan saw any more is still removed by the next scan.
    await job.upsertScanned(page(0, 150), 3);
    await job.dropUnseen(3);
    expect((await screen.localAssets()).length, 150);
    await screen.close();
    await job.close();
    await deleteDatabase(path);
  });

  testWidgets('two connections replacing the server list at once both finish', (
    tester,
  ) async {
    final path = p.join(await getDatabasesPath(), 'contention_test.db');
    await deleteDatabase(path);
    final screen = await AppDb.open(path: path);
    final job = await AppDb.open(path: path);
    List<RemoteAsset> list(String tag) => <RemoteAsset>[
      for (var i = 0; i < 200; i++)
        RemoteAsset(
          remoteId: '$tag-$i',
          checksum: '$i'.padLeft(40, 'a'),
          name: '$tag-$i.jpg',
          takenMs: i,
        ),
    ];
    final started = Stopwatch()..start();
    await Future.wait(<Future<void>>[
      for (var round = 0; round < 15; round++) ...<Future<void>>[
        screen.replaceRemote(list('screen')),
        job.replaceRemote(list('job')),
      ],
    ]).timeout(const Duration(seconds: 40));
    final seconds = started.elapsedMilliseconds / 1000;
    // ignore: avoid_print
    print(
      'CONTENTION 30 concurrent replaces of 200 rows on two connections: ${started.elapsedMilliseconds} ms',
    );
    expect((await screen.remoteAssets()).length, 200);
    // 30 replaces of 200 rows take well under a second each once nothing waits on a lock.
    expect(seconds, lessThan(20));
    await screen.close();
    await job.close();
    await deleteDatabase(path);
  });
}
