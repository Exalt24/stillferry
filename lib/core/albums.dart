/// An album on the server and one of its files, as far as keeping it on the phone needs.
library;

class Album {
  const Album({
    required this.id,
    required this.name,
    required this.count,
    required this.owned,
    required this.shared,
    this.coverId,
  });

  final String id;
  final String name;
  final int count;

  /// Made by the person whose key this is. Others are shared with them.
  final bool owned;

  /// Somebody else can see it.
  final bool shared;

  /// The asset whose thumbnail stands for the album.
  final String? coverId;
}

class AlbumAsset {
  const AlbumAsset({
    required this.id,
    required this.checksum,
    required this.name,
    required this.mime,
    required this.takenMs,
    required this.size,
  });

  final String id;

  /// Lower case hex SHA-1 of the original file.
  final String checksum;
  final String name;
  final String mime;
  final int takenMs;

  /// Bytes of the original, 0 when the server does not know yet.
  final int size;

  bool get video => mime.startsWith('video/');
}

const Map<String, String> _mimeByExtension = <String, String>{
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'avif': 'image/avif',
  'bmp': 'image/bmp',
  'tif': 'image/tiff',
  'tiff': 'image/tiff',
  'dng': 'image/x-adobe-dng',
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  '3gp': 'video/3gpp',
  'webm': 'video/webm',
  'mkv': 'video/x-matroska',
  'avi': 'video/avi',
  'mts': 'video/mp2ts',
  'm2ts': 'video/mp2ts',
};

/// The media type to file it under: the server's own answer when it is a photo or video type, else
/// judged from the name, else from the kind of asset.
String mimeFor(String name, String? serverMime, {required bool video}) {
  final given = serverMime ?? '';
  if (given.startsWith('image/') || given.startsWith('video/')) return given;
  final dot = name.lastIndexOf('.');
  final known = dot < 0
      ? null
      : _mimeByExtension[name.substring(dot + 1).toLowerCase()];
  return known ?? (video ? 'video/mp4' : 'image/jpeg');
}
