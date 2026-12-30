import 'dart:io';

import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';

AlbumAsset asset(String content, {int? size, int? takenMs, String? id}) =>
    AlbumAsset(
      id: id ?? 'id-$content',
      checksum: content,
      name: '$content.jpg',
      mime: 'image/jpeg',
      takenMs: takenMs ?? content.hashCode.abs() % 100000,
      size: size ?? 100,
    );

class MemKeepStore implements KeepStore {
  final Map<String, KeptAlbum> albumRows = <String, KeptAlbum>{};
  final Map<String, List<AlbumAsset>> memberRows = <String, List<AlbumAsset>>{};
  final Map<String, KeptFile> fileRows = <String, KeptFile>{};

  @override
  Future<List<KeptAlbum>> albums() async => albumRows.values.toList();
  @override
  Future<void> putAlbum(KeptAlbum album) async => albumRows[album.id] = album;
  @override
  Future<void> deleteAlbum(String id) async {
    albumRows.remove(id);
    memberRows.remove(id);
  }

  @override
  Future<List<AlbumAsset>> members(String albumId) async =>
      List<AlbumAsset>.of(memberRows[albumId] ?? const <AlbumAsset>[]);
  @override
  Future<void> setMembers(String albumId, List<AlbumAsset> assets) async =>
      memberRows[albumId] = List<AlbumAsset>.of(assets);
  @override
  Future<List<KeptFile>> files() async => fileRows.values.toList();
  @override
  Future<void> putFile(KeptFile file) async => fileRows[file.checksum] = file;
  @override
  Future<bool> updateFile(KeptFile file) async {
    if (!fileRows.containsKey(file.checksum)) return false;
    fileRows[file.checksum] = file;
    return true;
  }

  @override
  Future<void> deleteFile(String checksum) async => fileRows.remove(checksum);
  @override
  Future<KeptFile?> file(String checksum) async => fileRows[checksum];
  @override
  Future<({KeptFile? next, int count})> due(int nowMs, Set<String> skip) async {
    final due = [
      for (final f in fileRows.values)
        if ((f.state == KeptState.waiting ||
                (f.state == KeptState.retry && f.nextAttemptMs <= nowMs)) &&
            !skip.contains(f.checksum))
          f,
    ]..sort((a, b) => b.takenMs.compareTo(a.takenMs));
    return (next: due.firstOrNull, count: due.length);
  }

  @override
  Future<Set<int>> mediaIds() async => {
    for (final f in fileRows.values) ?f.mediaId,
  };

  /// The files handed back to the person.
  final Set<int> own = <int>{};

  @override
  Future<void> markOwn(int mediaId) async => own.add(mediaId);
}

/// The server: albums by id. A missing id is a deleted album.
class FakeAlbums implements KeepRemote {
  final Map<String, List<AlbumAsset>> albums = <String, List<AlbumAsset>>{};

  /// Thrown by the next calls while set.
  ApiFailure? listingFault;
  ApiFailure? fetchFault;

  /// The server answers with this many fewer assets than it counts.
  int short = 0;
  bool damage = false;
  int fetches = 0;
  void Function()? onListing;

  /// Runs while a file is coming in.
  Future<void> Function()? onFetch;

  /// Private downloads by checksum.
  final Map<String, String> parts = <String, String>{};

  @override
  Future<AlbumListing> listing(String albumId) async {
    onListing?.call();
    final fault = listingFault;
    if (fault != null) throw ApiException(fault, 'no');
    final found = albums[albumId];
    if (found == null) {
      throw const ApiException(ApiFailure.rejected, 'gone', 400);
    }
    final cut = short > found.length ? found.length : short;
    return AlbumListing(
      name: albumId,
      shared: false,
      count: found.length,
      assets: found.sublist(cut),
    );
  }

  @override
  Future<String> fetch(
    KeptFile file, {
    void Function(int received)? onBytes,
    bool Function()? stopped,
  }) async {
    fetches++;
    await onFetch?.call();
    final fault = fetchFault;
    if (fault != null) throw ApiException(fault, 'no');
    final path = 'part:${file.checksum}';
    parts[path] = damage ? 'damaged' : file.checksum;
    onBytes?.call(file.size);
    return path;
  }

  @override
  Future<void> discard(String checksum) async => parts.remove('part:$checksum');
}

/// The process dying: not an [Exception], so the engine cannot catch it.
class PhoneDied extends Error {}

class FakeFile {
  FakeFile(this.id, this.folder, this.content, this.size);

  final int id;
  String folder;

  /// Stands for the bytes: its SHA-1 is itself.
  String content;
  int size;
  int modifiedMs = 1;
  bool trashed = false;
}

class FakePhone implements KeepDevice {
  FakePhone(this.server);

  final FakeAlbums server;
  final Map<int, FakeFile> mine = <int, FakeFile>{};
  Set<String> others = <String>{};
  int free = 1 << 40;
  int _next = 1;

  /// Ids this app wrote, and the content it wrote.
  final Map<int, String> written = <int, String>{};
  final List<int> deleted = <int>[];
  int deletedEdited = 0;
  bool refuseDelete = false;

  /// The process dies right after the file entered the library.
  bool killAfterPublish = false;

  /// Runs right after a file entered the library.
  Future<void> Function()? onPublish;

  DeviceFile _view(FakeFile f) => DeviceFile(
    id: f.id,
    folder: f.folder,
    size: f.size,
    modifiedMs: f.modifiedMs,
    path: 'file:${f.id}',
    trashed: f.trashed,
  );

  @override
  Future<DeviceFile?> stat(int mediaId) async {
    final f = mine[mediaId];
    return f == null ? null : _view(f);
  }

  @override
  Future<List<DeviceFile>> list([String? folder]) async => [
    for (final f in mine.values)
      if (!f.trashed && (folder == null || f.folder == folder)) _view(f),
  ];

  @override
  Future<String> sha1(String path) async => path.startsWith('part:')
      ? server.parts[path] ?? (throw const FileSystemException('gone'))
      : mine[int.parse(path.substring(5))]!.content;

  @override
  Future<DeviceFile> publish(String source, KeptFile file) async {
    final f = FakeFile(_next++, file.folder, server.parts[source]!, file.size);
    mine[f.id] = f;
    written[f.id] = f.content;
    if (killAfterPublish) {
      killAfterPublish = false;
      throw PhoneDied();
    }
    await onPublish?.call();
    return _view(f);
  }

  @override
  Future<bool> delete(int mediaId) async {
    if (refuseDelete) return false;
    final f = mine.remove(mediaId);
    if (f == null) return true;
    deleted.add(mediaId);
    if (written[mediaId] != f.content) deletedEdited++;
    return true;
  }

  @override
  Future<DeviceFile?> move(int mediaId, String folder) async {
    final f = mine[mediaId];
    if (f == null) return null;
    f.folder = folder;
    return _view(f);
  }

  @override
  Future<int> freeBytes() async => free;

  @override
  Future<Set<String>> otherChecksums() async => others;
}
