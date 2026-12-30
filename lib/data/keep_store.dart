import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../core/albums.dart';
import '../core/keep_engine.dart';
import 'app_db.dart';
import 'busy_retry.dart';

/// The kept tables behind the engine's store interface.
class SqliteKeepStore implements KeepStore {
  SqliteKeepStore(this._db);

  final AppDb _db;

  @override
  Future<List<KeptAlbum>> albums() async => [
    for (final r in await _db.db.query('kept_albums', orderBy: 'added_ms, id'))
      KeptAlbum(
        id: r['id']! as String,
        name: r['name']! as String,
        folder: r['folder']! as String,
        owned: r['owned'] == 1,
        shared: r['shared'] == 1,
        addedMs: r['added_ms']! as int,
        checkedMs: r['checked_ms']! as int,
        problem: AlbumProblem.values[r['problem']! as int],
        held: (jsonDecode(r['held']! as String) as List<Object?>)
            .cast<String>()
            .toSet(),
      ),
  ];

  @override
  Future<void> putAlbum(KeptAlbum a) => retryWhileBusy(
    () => _db.db.insert('kept_albums', <String, Object?>{
      'id': a.id,
      'name': a.name,
      'folder': a.folder,
      'owned': a.owned ? 1 : 0,
      'shared': a.shared ? 1 : 0,
      'added_ms': a.addedMs,
      'checked_ms': a.checkedMs,
      'problem': a.problem.index,
      'held': jsonEncode(a.held.toList()),
    }, conflictAlgorithm: ConflictAlgorithm.replace),
  );

  @override
  Future<void> deleteAlbum(String id) => retryWhileBusy(() async {
    final batch = _db.db.batch()
      ..delete('kept_albums', where: 'id = ?', whereArgs: [id])
      ..delete('kept_members', where: 'album_id = ?', whereArgs: [id]);
    await batch.commit(noResult: true);
  });

  @override
  Future<List<AlbumAsset>> members(String albumId) async => [
    for (final r in await _db.db.query(
      'kept_members',
      where: 'album_id = ?',
      whereArgs: [albumId],
      orderBy: 'taken_ms DESC, asset_id',
    ))
      AlbumAsset(
        id: r['asset_id']! as String,
        checksum: r['checksum']! as String,
        name: r['name']! as String,
        mime: r['mime']! as String,
        takenMs: r['taken_ms']! as int,
        size: r['size']! as int,
      ),
  ];

  @override
  Future<void> setMembers(String albumId, List<AlbumAsset> assets) =>
      retryWhileBusy(() async {
        final batch = _db.db.batch()
          ..delete('kept_members', where: 'album_id = ?', whereArgs: [albumId]);
        for (final a in assets) {
          batch.insert('kept_members', <String, Object?>{
            'album_id': albumId,
            'asset_id': a.id,
            'checksum': a.checksum,
            'name': a.name,
            'mime': a.mime,
            'taken_ms': a.takenMs,
            'size': a.size,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      });

  @override
  Future<List<KeptFile>> files() async => [
    for (final r in await _db.db.query('kept_files')) _file(r),
  ];

  KeptFile _file(Map<String, Object?> r) => KeptFile(
    checksum: r['checksum']! as String,
    assetId: r['asset_id']! as String,
    name: r['name']! as String,
    mime: r['mime']! as String,
    takenMs: r['taken_ms']! as int,
    size: r['size']! as int,
    folder: r['folder']! as String,
    state: KeptState.values[r['state']! as int],
    mediaId: r['media_id'] as int?,
    modifiedMs: r['modified_ms']! as int,
    attempts: r['attempts']! as int,
    nextAttemptMs: r['next_attempt_ms']! as int,
    error: r['error'] as String?,
  );

  @override
  Future<KeptFile?> file(String checksum) async {
    final rows = await _db.db.query(
      'kept_files',
      where: 'checksum = ?',
      whereArgs: [checksum],
    );
    return rows.isEmpty ? null : _file(rows.single);
  }

  @override
  Future<({KeptFile? next, int count})> due(int nowMs, Set<String> skip) async {
    final where = StringBuffer(
      '(state = ${KeptState.waiting.index} OR '
      '(state = ${KeptState.retry.index} AND next_attempt_ms <= ?))',
    );
    if (skip.isNotEmpty) {
      where.write(
        ' AND checksum NOT IN (${List.filled(skip.length, '?').join(',')})',
      );
    }
    final args = <Object>[nowMs, ...skip];
    final first = await _db.db.query(
      'kept_files',
      where: '$where',
      whereArgs: args,
      orderBy: 'taken_ms DESC, checksum',
      limit: 1,
    );
    if (first.isEmpty) return (next: null, count: 0);
    final count = await _db.db.rawQuery(
      'SELECT COUNT(*) AS n FROM kept_files WHERE $where',
      args,
    );
    return (next: _file(first.single), count: count.single['n']! as int);
  }

  @override
  Future<Set<int>> mediaIds() async => {
    for (final r in await _db.db.query(
      'kept_files',
      columns: const <String>['media_id'],
      where: 'media_id IS NOT NULL',
    ))
      r['media_id']! as int,
  };

  @override
  Future<void> markOwn(int mediaId) => retryWhileBusy(
    () => _db.db.insert('own_files', <String, Object?>{
      'media_id': mediaId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore),
  );

  @override
  Future<void> putFile(KeptFile f) => retryWhileBusy(
    () => _db.db.insert(
      'kept_files',
      _row(f),
      conflictAlgorithm: ConflictAlgorithm.replace,
    ),
  );

  @override
  Future<bool> updateFile(KeptFile f) async {
    var changed = 0;
    await retryWhileBusy(
      () async => changed = await _db.db.update(
        'kept_files',
        _row(f),
        where: 'checksum = ?',
        whereArgs: [f.checksum],
      ),
    );
    return changed > 0;
  }

  Map<String, Object?> _row(KeptFile f) => <String, Object?>{
    'checksum': f.checksum,
    'asset_id': f.assetId,
    'name': f.name,
    'mime': f.mime,
    'taken_ms': f.takenMs,
    'size': f.size,
    'folder': f.folder,
    'state': f.state.index,
    'media_id': f.mediaId,
    'modified_ms': f.modifiedMs,
    'attempts': f.attempts,
    'next_attempt_ms': f.nextAttemptMs,
    'error': f.error,
  };

  @override
  Future<void> deleteFile(String checksum) => retryWhileBusy(
    () => _db.db.delete(
      'kept_files',
      where: 'checksum = ?',
      whereArgs: [checksum],
    ),
  );
}
