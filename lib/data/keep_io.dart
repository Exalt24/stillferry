/// The engine's two outside worlds: the server over HTTP and the phone's media library.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:stillferry_media/stillferry_media.dart';

import '../core/albums.dart';
import '../core/keep_engine.dart';
import '../core/sha1.dart';
import '../core/upload_engine.dart';
import 'app_db.dart';
import 'immich_http.dart';

class ImmichKeepRemote implements KeepRemote {
  ImmichKeepRemote(this.api, this.parts);

  final ImmichHttpApi api;

  /// Where downloads live until they are whole. Private to the app and not a cache Android may
  /// empty, so a large video continues where it stopped.
  final Directory parts;

  File _part(String checksum) => File(p.join(parts.path, '$checksum.part'));

  @override
  Future<AlbumListing> listing(String albumId) async {
    if (isRule(albumId)) {
      var name = ruleName(albumId);
      final person = rulePerson(albumId);
      if (person != null) {
        try {
          name = await api.personName(person);
        } on ApiException catch (e) {
          // A key without person.read still searches: the name it was kept under stays.
          if (e.status != 403) rethrow;
        }
      }
      // A search has no count of its own. Every page is read or the call throws, and an empty
      // answer is held by the large removal guard.
      final assets = await api.albumAssets(albumId);
      return AlbumListing(
        name: name,
        shared: false,
        count: assets.length,
        assets: assets,
      );
    }
    // The count first: an item added in between only makes the list longer than it.
    final album = await api.album(albumId);
    return AlbumListing(
      name: album.name,
      shared: album.shared,
      count: album.count,
      assets: await api.albumAssets(albumId),
    );
  }

  @override
  Future<String> fetch(
    KeptFile file, {
    void Function(int received)? onBytes,
    bool Function()? stopped,
  }) async {
    await parts.create(recursive: true);
    final target = _part(file.checksum);
    await api.downloadOriginal(
      file.assetId,
      target,
      size: file.size,
      onBytes: onBytes,
      stopped: stopped,
    );
    return target.path;
  }

  @override
  Future<void> discard(String checksum) async {
    final file = _part(checksum);
    if (await file.exists()) await file.delete();
  }
}

/// Whether a MediaStore path is one of the kept files. On Android 10 the videos are under Movies.
bool isKeptPath(String path) =>
    path.contains('/Pictures/Stillferry/') ||
    path.contains('/Movies/Stillferry/');

class MediaKeepDevice implements KeepDevice {
  MediaKeepDevice(this.media, this.db);

  final MediaStoreClient media;
  final AppDb db;

  DeviceFile _file(KeptMedia m) => DeviceFile(
    id: m.id,
    folder: m.folder,
    size: m.size,
    modifiedMs: m.modifiedMs,
    path: m.path,
    trashed: m.trashed,
  );

  /// Null for a file that is gone; one in the phone's trash says so.
  @override
  Future<DeviceFile?> stat(int mediaId) async {
    final m = await media.keptStat(mediaId);
    return m == null ? null : _file(m);
  }

  @override
  Future<List<DeviceFile>> list([String? folder]) async => [
    for (final m in await media.keptList(folder)) _file(m),
  ];

  @override
  Future<String> sha1(String path) async {
    final result = (await hashFilesInIsolate([HashJob(0, path)])).single;
    if (result.checksum.isNotEmpty) return result.checksum;
    // Android 10 refuses the path, the media library does not.
    final other = await media.sha1ByPath(path);
    if (other == null) {
      throw FileSystemException(result.error ?? 'cannot read', path);
    }
    return other;
  }

  @override
  Future<DeviceFile> publish(String source, KeptFile file) async => _file(
    await media.keptPublish(
      source: source,
      folder: file.folder,
      name: file.name,
      mime: file.mime,
      takenMs: file.takenMs,
    ),
  );

  @override
  Future<bool> delete(int mediaId) => media.keptDelete(mediaId);

  @override
  Future<DeviceFile?> move(int mediaId, String folder) async {
    final m = await media.keptMove(mediaId, folder);
    return m == null ? null : _file(m);
  }

  @override
  Future<int> freeBytes() => media.freeBytes();

  /// From the hashes the last scan took. Only a phone with photo access has any.
  @override
  Future<Set<String>> otherChecksums() async {
    final p = await media.permissionStatus();
    if (p != MediaPermission.granted && p != MediaPermission.limited) {
      return const <String>{};
    }
    final own = <int>{for (final m in await media.keptList()) m.id};
    return _stillThere(await db.checksumPaths(own));
  }
}

/// One look at the disk per photo, off the thread that draws the screen.
Future<Set<String>> _stillThere(List<(String, String)> files) => Isolate.run(
  () => <String>{
    for (final (path, checksum) in files)
      if (File(path).existsSync()) checksum,
  },
);
