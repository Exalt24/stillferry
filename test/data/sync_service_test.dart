import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:stillferry/background/upload_job.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/data/app_db.dart';
import 'package:stillferry/data/sync_service.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../support/world.dart';

/// Android 10's media library: it sorts, and ignores how many rows were asked for and from where.
class _NoPaging extends MediaStoreClient {
  _NoPaging(this.items);

  final List<MediaItem> items;
  int calls = 0;

  @override
  Future<List<MediaItem>> page(int offset, int limit) async {
    if (++calls > 20) throw StateError('the scan never ends');
    return items;
  }

  @override
  Future<bool> hasMediaLocation() async => true;
}

void main() {
  late World w;
  setUp(() async => w = await World.create());
  tearDown(() => w.close());

  test('a library that ignores paging is still read once and ends', () async {
    final media = _NoPaging([
      for (var i = 1; i <= 900; i++)
        MediaItem(
          id: i,
          name: '$i.jpg',
          takenMs: i,
          modifiedMs: i,
          size: 1,
          width: 1,
          height: 1,
          mime: 'image/jpeg',
          path: '/x/$i.jpg',
        ),
    ]);
    final seen = await SyncService(db: w.db, media: media).scan();
    expect(seen, 900);
    expect((await w.db.localAssets()).length, 900);
    expect(media.calls, lessThan(4));
  });

  group('location access', () {
    late SyncService sync;

    setUp(() => sync = SyncService(db: w.db, media: w.media));

    /// The bytes an app reads change with the right: a geotag is blanked without it. Size and
    /// modified time stay.
    Future<void> read(String bytes, {required bool location}) async {
      w.phone.location = location;
      await File('${w.dir.path}/DCIM/IMG_1.jpg').writeAsString(bytes);
      await sync.scan();
      await sync.hashPending();
    }

    Future<int> queued() async {
      await w.signedIn(backup: true);
      final api = apiFor((await w.settings.server())!);
      addTearDown(api.close);
      final engine = engineFor(w.db, api, w.settings, () => 0);
      await engine.enqueue(await w.db.backupAssets(), {
        for (final r in await w.db.remoteAssets()) r.checksum,
      });
      return (await engine.store.items()).length;
    }

    Future<String> onServer() async {
      final a = (await w.db.localAssets()).single;
      await w.db.putRemote(
        RemoteAsset(
          remoteId: 'r1',
          checksum: a.checksum!,
          name: a.name,
          takenMs: a.takenMs,
          video: false,
        ),
      );
      return a.checksum!;
    }

    test('given later, what the server holds is not sent again', () async {
      await w.photo(1, 'no-gps-here');
      await w.signedIn(backup: true);
      await read('no-gps-here', location: false);
      final sent = await onServer();

      await read('with-gps-ok', location: true);

      expect(await queued(), 0);
      expect((await w.db.localAssets()).single.checksum, sent);
    });

    test('taken away, what the server holds is not sent again', () async {
      await w.photo(1, 'with-gps-ok');
      await w.signedIn(backup: true);
      await read('with-gps-ok', location: true);
      await onServer();

      await read('no-gps-here', location: false);

      expect(await queued(), 0);
    });

    test('a file the server does not hold is read again', () async {
      await w.photo(1, 'no-gps-here');
      await w.signedIn(backup: true);
      await read('no-gps-here', location: false);
      final before = (await w.db.localAssets()).single.checksum;

      await read('with-gps-ok', location: true);

      expect((await w.db.localAssets()).single.checksum, isNot(before));
      expect(await queued(), 1);
    });
  });

  test(
    'a database from the version before gains the counters and keeps its rows',
    () async {
      final path = '${w.dir.path}/old.db';
      final old = await openDatabase(
        path,
        version: 3,
        singleInstance: false,
        onCreate: (d, v) async {
          for (final statement in const <String>[
            'CREATE TABLE local_assets(id INTEGER PRIMARY KEY, name TEXT NOT NULL, taken_ms INTEGER NOT NULL, modified_ms INTEGER NOT NULL, size INTEGER NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL, mime TEXT NOT NULL, path TEXT NOT NULL, checksum TEXT, checksum_size INTEGER, checksum_modified INTEGER, seen_gen INTEGER NOT NULL DEFAULT 0)',
            'CREATE TABLE remote_assets(remote_id TEXT PRIMARY KEY, checksum TEXT NOT NULL, name TEXT NOT NULL, taken_ms INTEGER NOT NULL, video INTEGER NOT NULL DEFAULT 0)',
            'CREATE TABLE uploads(local_id INTEGER PRIMARY KEY, checksum TEXT NOT NULL, path TEXT NOT NULL, name TEXT NOT NULL, taken_ms INTEGER NOT NULL, modified_ms INTEGER NOT NULL, status INTEGER NOT NULL, attempts INTEGER NOT NULL, next_attempt_ms INTEGER NOT NULL, leased_ms INTEGER NOT NULL, remote_id TEXT, last_error TEXT, duplicate INTEGER NOT NULL, upload_url TEXT)',
            'CREATE TABLE server_trash(checksum TEXT PRIMARY KEY)',
            'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
            'CREATE TABLE kept_albums(id TEXT PRIMARY KEY, name TEXT NOT NULL, folder TEXT NOT NULL, owned INTEGER NOT NULL, shared INTEGER NOT NULL, added_ms INTEGER NOT NULL, checked_ms INTEGER NOT NULL, problem INTEGER NOT NULL, held TEXT NOT NULL)',
            'CREATE TABLE kept_members(album_id TEXT NOT NULL, asset_id TEXT NOT NULL, checksum TEXT NOT NULL, name TEXT NOT NULL, mime TEXT NOT NULL, taken_ms INTEGER NOT NULL, size INTEGER NOT NULL, PRIMARY KEY(album_id, asset_id))',
            'CREATE TABLE kept_files(checksum TEXT PRIMARY KEY, asset_id TEXT NOT NULL, name TEXT NOT NULL, mime TEXT NOT NULL, taken_ms INTEGER NOT NULL, size INTEGER NOT NULL, folder TEXT NOT NULL, state INTEGER NOT NULL, media_id INTEGER, modified_ms INTEGER NOT NULL, attempts INTEGER NOT NULL, next_attempt_ms INTEGER NOT NULL, error TEXT)',
            "INSERT INTO local_assets VALUES(1,'a',1,1,1,1,1,'image/jpeg','/a','aa',1,1,0)",
          ]) {
            await d.execute(statement);
          }
        },
      );
      await old.close();

      final db = await AppDb.open(path: path);
      addTearDown(db.close);
      expect((await db.backupAssets()).single.checksum, 'aa');
      final before = await db.revision('timeline');
      await db.putRemote(
        const RemoteAsset(
          remoteId: 'r',
          checksum: 'aa',
          name: 'a',
          takenMs: 1,
          video: false,
        ),
      );
      expect(await db.revision('timeline'), greaterThan(before));
      expect(await db.revision('kept'), 0);
    },
  );
}
