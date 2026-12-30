import 'package:stillferry_media/stillferry_media.dart';

import '../config.dart';
import '../core/models.dart';
import '../core/sha1.dart';
import '../core/upload_engine.dart';
import 'app_db.dart';
import 'immich_http.dart';

/// Keeps the local table in step with the device library and the server.
class SyncService {
  SyncService({
    required this.db,
    required this.media,
    this.scanPageSize = 400,
    this.hashBatch = 24,
  });

  final AppDb db;
  final MediaStoreClient media;

  /// Photos per MediaStore call.
  final int scanPageSize;

  /// Files per hashing isolate.
  final int hashBatch;

  /// Reads the whole MediaStore photo and video list into the table. Files that vanished are dropped
  /// only when the scan reached the end.
  Future<int> scan() async {
    final generation = DateTime.now().microsecondsSinceEpoch;
    var offset = 0;
    final seen = <int>{};
    while (true) {
      final items = await media.page(offset, scanPageSize);
      final before = seen.length;
      seen.addAll(items.map((m) => m.id));
      // A library that ignores the limit or the offset hands the same items out again.
      if (seen.length == before) break;
      await db.upsertScanned(items, generation);
      offset += items.length;
      if (items.length != scanPageSize) break;
    }
    await db.dropUnseen(generation);
    await _checkLocationAccess();
    return seen.length;
  }

  /// Android hands out different bytes with and without access to GPS positions, so a change in that
  /// access means checksums have to be taken again.
  Future<void> _checkLocationAccess() async {
    final now = await media.hasMediaLocation() ? '1' : '0';
    final before = await db.setting(SettingKeys.hashedWithLocation);
    if (before == now) return;
    if (before != null) await db.accessChanged();
    await db.putSetting(SettingKeys.hashedWithLocation, now);
  }

  /// SHA-1 of every photo that has none or changed, hashed in isolates, written back in batches.
  Future<int> hashPending({
    void Function(int done, int total)? onProgress,
  }) async {
    final todo = await db.needingChecksum();
    final byId = {for (final a in todo) a.id: a};
    var done = 0;
    for (var i = 0; i < todo.length; i += hashBatch) {
      final slice = todo.sublist(
        i,
        i + hashBatch > todo.length ? todo.length : i + hashBatch,
      );
      final results = await hashFilesInIsolate([
        for (final a in slice) HashJob(a.id, a.path),
      ]);
      await db.putChecksums({
        for (final r in results)
          if (r.checksum.isNotEmpty) r.key: r.checksum,
      }, byId);
      done += slice.length;
      onProgress?.call(done, todo.length);
    }
    return todo.length;
  }

  /// Lists the server, then asks it about every device checksum the list did not show (archived,
  /// hidden or trashed items), so that "on the server" is always the server's own answer.
  Future<int> refreshRemote(ImmichHttpApi api) async {
    final remote = await api.listRemote();
    final listed = <String>{for (final r in remote) r.checksum};
    final unmatched = [
      for (final a in await db.backupAssets())
        if (a.checksum != null && !listed.contains(a.checksum)) a,
    ];
    final trashed = <String>{};
    for (var i = 0; i < unmatched.length; i += 500) {
      final slice = unmatched.skip(i).take(500).toList();
      final byId = {for (final a in slice) a.id: a};
      final verdicts = await api.checkBulk([
        for (final a in slice) CheckRequest(a.id, a.checksum!),
      ]);
      for (final v in verdicts) {
        final a = byId[v.id];
        if (a == null || v.accept) continue;
        if (v.trashed) {
          trashed.add(a.checksum!);
        } else {
          remote.add(
            RemoteAsset(
              remoteId: v.remoteId ?? 'checked-${a.id}',
              checksum: a.checksum!,
              name: a.name,
              takenMs: a.takenMs,
              video: a.mime.startsWith('video/'),
            ),
          );
        }
      }
    }
    await db.replaceTrash(trashed);
    await db.replaceRemote(remote);
    await db.dropStaleChecksums();
    return remote.length;
  }
}
