import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/data/app_db.dart';
import 'package:stillferry/data/keep_store.dart';
import 'package:stillferry/data/settings.dart';
import 'package:stillferry_media/stillferry_media.dart';

/// The kept tables on a real sqflite: the round trip, and what an upgrade from 1.1 does.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<String> fresh(String name) async {
    final path = p.join(await getDatabasesPath(), name);
    await deleteDatabase(path);
    return path;
  }

  testWidgets('kept albums, members and files come back as they went in', (
    tester,
  ) async {
    final path = await fresh('keep_store_test.db');
    final db = await AppDb.open(path: path);
    final store = SqliteKeepStore(db);
    await store.putAlbum(
      const KeptAlbum(
        id: 'a',
        name: 'Family',
        folder: 'Family',
        shared: true,
        addedMs: 1,
        checkedMs: 2,
        problem: AlbumProblem.incomplete,
        held: {'x'},
      ),
    );
    const asset = AlbumAsset(
      id: 'x',
      checksum: 'c',
      name: 'n.jpg',
      mime: 'image/jpeg',
      takenMs: 3,
      size: 4,
    );
    await store.setMembers('a', [asset]);
    await store.setMembers('a', [asset]);
    await store.putFile(
      const KeptFile(
        checksum: 'c',
        assetId: 'x',
        name: 'n.jpg',
        mime: 'image/jpeg',
        takenMs: 3,
        size: 4,
        folder: 'Family',
        state: KeptState.lost,
        mediaId: 9,
        modifiedMs: 5,
        attempts: 2,
        nextAttemptMs: 6,
        error: 'e',
      ),
    );
    final album = (await store.albums()).single;
    expect(
      [album.shared, album.owned, album.problem, album.held],
      [
        true,
        true,
        AlbumProblem.incomplete,
        {'x'},
      ],
    );
    expect((await store.members('a')).single.size, 4);
    final file = (await store.files()).single;
    expect(
      [file.state, file.mediaId, file.attempts, file.error],
      [KeptState.lost, 9, 2, 'e'],
    );
    await store.deleteAlbum('a');
    expect(await store.members('a'), isEmpty);
    await db.forgetKept();
    expect(await store.files(), isEmpty);
    await db.close();
    await deleteDatabase(path);
  });

  testWidgets('an upgrade with a key keeps backup on, a new install is off', (
    tester,
  ) async {
    final path = await fresh('upgrade_test.db');
    // The tables of schema 2 that the upgrade reads or leaves alone.
    final old = await openDatabase(
      path,
      version: 2,
      onCreate: (d, v) async {
        await d.execute(
          'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        await d.execute(
          "INSERT INTO settings VALUES('api_key', 'k'), ('server_url', 'u')",
        );
        for (final table in const <String>[
          'local_assets(id INTEGER PRIMARY KEY, name TEXT NOT NULL, taken_ms INTEGER NOT NULL, modified_ms INTEGER NOT NULL, size INTEGER NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL, mime TEXT NOT NULL, path TEXT NOT NULL, checksum TEXT, checksum_size INTEGER, checksum_modified INTEGER, seen_gen INTEGER NOT NULL DEFAULT 0)',
          'remote_assets(remote_id TEXT PRIMARY KEY, checksum TEXT NOT NULL, name TEXT NOT NULL, taken_ms INTEGER NOT NULL, video INTEGER NOT NULL DEFAULT 0)',
          'uploads(local_id INTEGER PRIMARY KEY, checksum TEXT NOT NULL, path TEXT NOT NULL, name TEXT NOT NULL, taken_ms INTEGER NOT NULL, modified_ms INTEGER NOT NULL, status INTEGER NOT NULL, attempts INTEGER NOT NULL, next_attempt_ms INTEGER NOT NULL, leased_ms INTEGER NOT NULL, remote_id TEXT, last_error TEXT, duplicate INTEGER NOT NULL, upload_url TEXT)',
          'server_trash(checksum TEXT PRIMARY KEY)',
        ]) {
          await d.execute('CREATE TABLE $table');
        }
      },
    );
    await old.close();
    final upgraded = await AppDb.open(path: path);
    expect(await AppSettings(upgraded).flag(SettingKeys.backupOn), isTrue);
    expect(await SqliteKeepStore(upgraded).albums(), isEmpty);
    // The counter the screen reads is moved by the database itself.
    final before = await upgraded.revision('timeline');
    await upgraded.db.execute("INSERT INTO server_trash VALUES('x')");
    expect(await upgraded.revision('timeline'), before + 1);
    await upgraded.close();

    final clean = await fresh('new_install_test.db');
    final db = await AppDb.open(path: clean);
    expect(await AppSettings(db).flag(SettingKeys.backupOn), isFalse);
    await db.upsertScanned(const [
      MediaItem(
        id: 1,
        name: 'a.jpg',
        takenMs: 1,
        modifiedMs: 1,
        size: 1,
        width: 1,
        height: 1,
        mime: 'image/jpeg',
        path: '/storage/emulated/0/DCIM/Camera/a.jpg',
      ),
      MediaItem(
        id: 2,
        name: 'b.jpg',
        takenMs: 1,
        modifiedMs: 1,
        size: 1,
        width: 1,
        height: 1,
        mime: 'image/jpeg',
        path: '/storage/emulated/0/Pictures/Stillferry/Family/b.jpg',
      ),
    ], 1);
    expect((await db.backupAssets()).map((a) => a.id), [1]);
    expect((await db.localAssets()).length, 2);
    await db.close();
    await deleteDatabase(path);
    await deleteDatabase(clean);
  });
}
