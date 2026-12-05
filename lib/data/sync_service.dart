import 'package:stillferry_media/stillferry_media.dart';

import '../core/sha1.dart';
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

  /// Reads the whole MediaStore image list into the table. Photos that vanished are dropped only
  /// when the scan reached the end.
  Future<int> scan() async {
    final generation = DateTime.now().microsecondsSinceEpoch;
    var offset = 0;
    var seen = 0;
    while (true) {
      final items = await media.page(offset, scanPageSize);
      if (items.isEmpty) break;
      await db.upsertScanned(items, generation);
      seen += items.length;
      offset += items.length;
      if (items.length < scanPageSize) break;
    }
    await db.dropUnseen(generation);
    return seen;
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

  Future<int> refreshRemote(ImmichHttpApi api) async {
    final remote = await api.listRemote();
    await db.replaceRemote(remote);
    return remote.length;
  }
}
