import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../core/models.dart';
import '../core/upload_engine.dart';
import 'busy_retry.dart';
import 'keep_io.dart' show isKeptPath;

/// The local SQLite file: device photos with their checksums, server photos, the upload queue and
/// a few settings. The UI and the WorkManager job each open their own connection to the same file,
/// so it runs in WAL mode with a busy timeout.
class AppDb {
  AppDb._(this.db);

  final Database db;

  static const int schemaVersion = 3;

  static Future<AppDb> open({String? path}) async {
    final file = path ?? p.join(await getDatabasesPath(), 'stillferry.db');
    // sqflite's Android side runs every statement of every connection on ONE shared worker thread.
    // The screen and the upload job each hold a connection, and a statement waiting for the other
    // side's write lock then blocks the very statement that would release it, until the busy
    // timeout (8 s here) ends. Four threads let the lock holder finish. Set in every isolate that
    // opens the file, before the first open.
    // The setter lives on a class sqflite marks deprecated but still honours on Android.
    // ignore: deprecated_member_use
    await Sqflite.devSetOptions(SqfliteOptions()..androidThreadCount = 4);
    // singleInstance is off on purpose: sqflite otherwise hands every caller in the process the same
    // native connection, so the WorkManager job closing its handle at the end of a run closed the one
    // the screen was still reading from (DatabaseException database_closed).
    final db = await openDatabase(
      file,
      singleInstance: false,
      version: schemaVersion,
      onConfigure: (d) async {
        await d.rawQuery('PRAGMA journal_mode=WAL');
        await d.rawQuery('PRAGMA busy_timeout=8000');
      },
      onCreate: (d, v) async {
        await d.execute(
          '''CREATE TABLE local_assets(
          id INTEGER PRIMARY KEY, name TEXT NOT NULL, taken_ms INTEGER NOT NULL, modified_ms INTEGER NOT NULL,
          size INTEGER NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL, mime TEXT NOT NULL,
          path TEXT NOT NULL, checksum TEXT, checksum_size INTEGER, checksum_modified INTEGER, seen_gen INTEGER NOT NULL DEFAULT 0)''',
        );
        await d.execute('''CREATE TABLE remote_assets(
          remote_id TEXT PRIMARY KEY, checksum TEXT NOT NULL, name TEXT NOT NULL, taken_ms INTEGER NOT NULL,
          video INTEGER NOT NULL DEFAULT 0)''');
        await d.execute(
          'CREATE INDEX remote_checksum ON remote_assets(checksum)',
        );
        await d.execute('''CREATE TABLE uploads(
          local_id INTEGER PRIMARY KEY, checksum TEXT NOT NULL, path TEXT NOT NULL, name TEXT NOT NULL,
          taken_ms INTEGER NOT NULL, modified_ms INTEGER NOT NULL, status INTEGER NOT NULL, attempts INTEGER NOT NULL,
          next_attempt_ms INTEGER NOT NULL, leased_ms INTEGER NOT NULL, remote_id TEXT, last_error TEXT,
          duplicate INTEGER NOT NULL, upload_url TEXT)''');
        await d.execute(_createTrash);
        await d.execute(
          'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
        );
        await _createKept(d);
      },
      onUpgrade: (d, from, to) async {
        if (from < 2) {
          await d.execute('ALTER TABLE uploads ADD COLUMN upload_url TEXT');
          await d.execute(_createTrash);
          await d.execute(
            'ALTER TABLE remote_assets ADD COLUMN video INTEGER NOT NULL DEFAULT 0',
          );
          // Version 1 hashed files with the GPS tags blanked, so every checksum is taken again.
          await d.execute('UPDATE local_assets SET checksum = NULL');
        }
        if (from < 3) {
          await _createKept(d);
          // Somebody who connected an earlier version was backing up: that stays on.
          await d.execute(
            "INSERT OR IGNORE INTO settings(key, value) SELECT 'backup_on', '1' "
            "FROM settings WHERE key = 'api_key'",
          );
        }
      },
    );
    return AppDb._(db);
  }

  Future<void> close() => db.close();

  static const String _createTrash =
      'CREATE TABLE server_trash(checksum TEXT PRIMARY KEY)';

  static Future<void> _createKept(Database d) async {
    await d.execute('''CREATE TABLE kept_albums(
      id TEXT PRIMARY KEY, name TEXT NOT NULL, folder TEXT NOT NULL, owned INTEGER NOT NULL,
      shared INTEGER NOT NULL, added_ms INTEGER NOT NULL, checked_ms INTEGER NOT NULL,
      problem INTEGER NOT NULL, held TEXT NOT NULL)''');
    await d.execute('''CREATE TABLE kept_members(
      album_id TEXT NOT NULL, asset_id TEXT NOT NULL, checksum TEXT NOT NULL, name TEXT NOT NULL,
      mime TEXT NOT NULL, taken_ms INTEGER NOT NULL, size INTEGER NOT NULL,
      PRIMARY KEY(album_id, asset_id))''');
    await d.execute('''CREATE TABLE kept_files(
      checksum TEXT PRIMARY KEY, asset_id TEXT NOT NULL, name TEXT NOT NULL, mime TEXT NOT NULL,
      taken_ms INTEGER NOT NULL, size INTEGER NOT NULL, folder TEXT NOT NULL, state INTEGER NOT NULL,
      media_id INTEGER, modified_ms INTEGER NOT NULL, attempts INTEGER NOT NULL,
      next_attempt_ms INTEGER NOT NULL, error TEXT)''');
  }

  /// Forgets which albums are kept, for another server or a sign out. The files stay on the phone.
  Future<void> forgetKept() => retryWhileBusy(() async {
    final batch = db.batch()
      ..delete('kept_albums')
      ..delete('kept_members')
      ..delete('kept_files');
    await batch.commit(noResult: true);
  });

  /// Forgets what is known about one server, for when the person signs in to another. With
  /// [keepSent] the finished uploads stay: the account is the same one.
  Future<void> forgetServer({bool keepSent = false}) =>
      retryWhileBusy(() async {
        final batch = db.batch()
          ..delete('remote_assets')
          ..delete('server_trash')
          ..delete(
            'uploads',
            where: keepSent ? 'status != ?' : null,
            whereArgs: keepSent ? <Object>[UploadStatus.done.index] : null,
          );
        await batch.commit(noResult: true);
      });

  /// Every file is hashed again on the next scan.
  Future<void> forgetChecksums() => retryWhileBusy(
    () => db.rawUpdate('UPDATE local_assets SET checksum = NULL'),
  );

  Future<void> replaceTrash(Set<String> checksums) => retryWhileBusy(() async {
    final batch = db.batch()..delete('server_trash');
    for (final c in checksums) {
      batch.insert('server_trash', <String, Object?>{'checksum': c});
    }
    await batch.commit(noResult: true);
  });

  Future<Set<String>> trashed() async => <String>{
    for (final r in await db.query('server_trash')) r['checksum']! as String,
  };

  // settings ---------------------------------------------------------------------------------

  Future<String?> setting(String key) async {
    final rows = await db.query('settings', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value']! as String;
  }

  Future<void> putSetting(String key, String value) => retryWhileBusy(
    () => db.insert('settings', <String, Object?>{
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace),
  );

  Future<void> deleteSetting(String key) => retryWhileBusy(
    () => db.delete('settings', where: 'key = ?', whereArgs: [key]),
  );

  // device photos -----------------------------------------------------------------------------

  /// Upserts one scan page. A photo whose size or modified time changed loses its checksum, so it is
  /// hashed again.
  Future<void> upsertScanned(List<MediaItem> items, int generation) =>
      retryWhileBusy(() => _upsertScanned(items, generation));

  Future<void> _upsertScanned(List<MediaItem> items, int generation) async {
    final batch = db.batch();
    for (final m in items) {
      // Two statements, not one upsert: Android 10 ships SQLite 3.22, and ON CONFLICT DO UPDATE
      // needs 3.24.
      batch.rawInsert(
        '''INSERT OR IGNORE INTO local_assets(id, name, taken_ms, modified_ms, size, width, height, mime, path, seen_gen)
           VALUES(?,?,?,?,?,?,?,?,?,?)''',
        [
          m.id,
          m.name,
          m.takenMs,
          m.modifiedMs,
          m.size,
          m.width,
          m.height,
          m.mime,
          m.path,
          generation,
        ],
      );
      batch.rawUpdate(
        '''UPDATE local_assets SET name=?, taken_ms=?, modified_ms=?, size=?, width=?, height=?, mime=?, path=?,
             seen_gen=MAX(seen_gen, ?) WHERE id=?''',
        [
          m.name,
          m.takenMs,
          m.modifiedMs,
          m.size,
          m.width,
          m.height,
          m.mime,
          m.path,
          generation,
          m.id,
        ],
      );
    }
    await batch.commit(noResult: true);
  }

  /// Removes photos no scan of this generation or a later one saw (deleted from the device). The
  /// screen and the upload job each run a scan, with generations taken from the clock: a row keeps
  /// the highest generation that saw it and only older rows go, so a scan that finishes late never
  /// deletes what the other scan has just written.
  Future<int> dropUnseen(int generation) => retryWhileBusy(
    () => db.delete(
      'local_assets',
      where: 'seen_gen < ?',
      whereArgs: [generation],
    ),
  );

  Future<List<LocalAsset>> localAssets() async {
    final rows = await db.query(
      'local_assets',
      orderBy: 'taken_ms DESC, id DESC',
    );
    return <LocalAsset>[for (final r in rows) _local(r)];
  }

  /// What backup may send: everything but the albums kept from the server.
  Future<List<LocalAsset>> backupAssets() async => [
    for (final a in await localAssets())
      if (!isKeptPath(a.path)) a,
  ];

  /// Photos with no checksum, or whose file changed since the checksum was taken.
  Future<List<LocalAsset>> needingChecksum() async {
    final rows = await db.query(
      'local_assets',
      where: 'checksum IS NULL OR checksum_size IS NOT size OR checksum_modified IS NOT modified_ms',
      orderBy: 'taken_ms DESC, id DESC',
    );
    return <LocalAsset>[for (final r in rows) _local(r)];
  }

  Future<void> putChecksums(
    Map<int, String> byId,
    Map<int, LocalAsset> assets,
  ) => retryWhileBusy(() => _putChecksums(byId, assets));

  Future<void> _putChecksums(
    Map<int, String> byId,
    Map<int, LocalAsset> assets,
  ) async {
    final batch = db.batch();
    byId.forEach((id, checksum) {
      final a = assets[id]!;
      batch.update(
        'local_assets',
        <String, Object?>{
          'checksum': checksum,
          'checksum_size': a.size,
          'checksum_modified': a.modifiedMs,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    });
    await batch.commit(noResult: true);
  }

  LocalAsset _local(Map<String, Object?> r) => LocalAsset(
    id: r['id']! as int,
    name: r['name']! as String,
    takenMs: r['taken_ms']! as int,
    modifiedMs: r['modified_ms']! as int,
    size: r['size']! as int,
    width: r['width']! as int,
    height: r['height']! as int,
    mime: r['mime']! as String,
    path: r['path']! as String,
    checksum: r['checksum'] as String?,
  );

  // server photos -----------------------------------------------------------------------------

  Future<void> replaceRemote(List<RemoteAsset> assets) =>
      retryWhileBusy(() => _replaceRemote(assets));

  /// One batch, not db.transaction: the batch runs as a single native call, so the write lock is
  /// held for the length of that call only. With db.transaction the lock stayed taken while the
  /// next statement waited in the queue, and two connections doing it at once stalled each other.
  Future<void> _replaceRemote(List<RemoteAsset> assets) async {
    final batch = db.batch()..delete('remote_assets');
    for (final a in assets) {
      batch.insert('remote_assets', <String, Object?>{
        'remote_id': a.remoteId,
        'checksum': a.checksum,
        'name': a.name,
        'taken_ms': a.takenMs,
        'video': a.video ? 1 : 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<void> putRemote(RemoteAsset a) => retryWhileBusy(
    () => db.insert('remote_assets', <String, Object?>{
      'remote_id': a.remoteId,
      'checksum': a.checksum,
      'name': a.name,
      'taken_ms': a.takenMs,
      'video': a.video ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace),
  );

  Future<List<RemoteAsset>> remoteAssets() async {
    final rows = await db.query('remote_assets');
    return <RemoteAsset>[
      for (final r in rows)
        RemoteAsset(
          remoteId: r['remote_id']! as String,
          checksum: r['checksum']! as String,
          name: r['name']! as String,
          takenMs: r['taken_ms']! as int,
          video: r['video'] == 1,
        ),
    ];
  }

  // upload queue ------------------------------------------------------------------------------

  Future<Map<UploadStatus, int>> queueCounts() async {
    final rows = await db.rawQuery(
      'SELECT status, COUNT(*) AS n FROM uploads GROUP BY status',
    );
    return <UploadStatus, int>{
      for (final r in rows)
        UploadStatus.values[r['status']! as int]: r['n']! as int,
    };
  }
}

/// The upload queue table behind the engine's store interface.
class SqliteUploadStore implements UploadStore {
  SqliteUploadStore(this._db);

  final AppDb _db;

  @override
  Future<List<UploadItem>> items() async {
    final rows = await _db.db.query('uploads');
    return <UploadItem>[
      for (final r in rows)
        UploadItem(
          localId: r['local_id']! as int,
          checksum: r['checksum']! as String,
          path: r['path']! as String,
          name: r['name']! as String,
          takenMs: r['taken_ms']! as int,
          modifiedMs: r['modified_ms']! as int,
          status: UploadStatus.values[r['status']! as int],
          attempts: r['attempts']! as int,
          nextAttemptMs: r['next_attempt_ms']! as int,
          leasedMs: r['leased_ms']! as int,
          remoteId: r['remote_id'] as String?,
          lastError: r['last_error'] as String?,
          duplicate: (r['duplicate']! as int) == 1,
          uploadUrl: r['upload_url'] as String?,
        ),
    ];
  }

  @override
  Future<void> remove(int localId) => retryWhileBusy(
    () => _db.db.delete('uploads', where: 'local_id = ?', whereArgs: [localId]),
  );

  @override
  Future<void> put(UploadItem i) => retryWhileBusy(
    () => _db.db.insert('uploads', <String, Object?>{
      'local_id': i.localId,
      'checksum': i.checksum,
      'path': i.path,
      'name': i.name,
      'taken_ms': i.takenMs,
      'modified_ms': i.modifiedMs,
      'status': i.status.index,
      'attempts': i.attempts,
      'next_attempt_ms': i.nextAttemptMs,
      'leased_ms': i.leasedMs,
      'remote_id': i.remoteId,
      'last_error': i.lastError,
      'duplicate': i.duplicate ? 1 : 0,
      'upload_url': i.uploadUrl,
    }, conflictAlgorithm: ConflictAlgorithm.replace),
  );
}
