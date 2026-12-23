/// Where a photo lives, judged from its SHA-1 checksum.
enum SyncState { localOnly, remoteOnly, both }

/// One cell of the timeline: a device photo, a server photo, or the same photo on both.
class TimelineItem {
  const TimelineItem({
    required this.key,
    required this.takenMs,
    required this.name,
    required this.state,
    this.localId,
    this.remoteId,
    this.checksum,
    this.video = false,
  });

  final bool video;

  /// Stable identity for the cell: the local id when there is one, else the remote id.
  final String key;
  final int takenMs;
  final String name;
  final SyncState state;
  final int? localId;
  final String? remoteId;
  final String? checksum;

  @override
  String toString() => 'TimelineItem($key, $state, $takenMs)';
}

/// A device photo as stored in the local table, with its checksum once hashed.
class LocalAsset {
  const LocalAsset({
    required this.id,
    required this.name,
    required this.takenMs,
    required this.modifiedMs,
    required this.size,
    required this.width,
    required this.height,
    required this.mime,
    required this.path,
    this.checksum,
  });

  final int id;
  final String name;
  final int takenMs;
  final int modifiedMs;
  final int size;
  final int width;
  final int height;
  final String mime;
  final String path;

  /// Lower case hex SHA-1, null until the file has been hashed.
  final String? checksum;

  LocalAsset withChecksum(String? value) => LocalAsset(
    id: id,
    name: name,
    takenMs: takenMs,
    modifiedMs: modifiedMs,
    size: size,
    width: width,
    height: height,
    mime: mime,
    path: path,
    checksum: value,
  );
}

/// A photo the server holds.
class RemoteAsset {
  const RemoteAsset({
    required this.remoteId,
    required this.checksum,
    required this.name,
    required this.takenMs,
    this.video = false,
  });

  final bool video;

  final String remoteId;

  /// Lower case hex SHA-1.
  final String checksum;
  final String name;
  final int takenMs;
}
