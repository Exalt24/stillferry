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

/// A keep rule is kept the way an album is, under an id of its own: favourites, the last N months, or
/// one person the server knows.
const String favouritesRule = 'rule:favorites';
const String _monthsRule = 'rule:months:';
const String _personRule = 'rule:person:';

String monthsRule(int months) => '$_monthsRule$months';
String personRule(String personId) => '$_personRule$personId';

bool isRule(String id) => id.startsWith('rule:');

/// A rule by age: what leaves it has usually only grown older.
bool isDateRule(String id) => id.startsWith(_monthsRule);

/// The oldest capture time a date rule still covers at [now], else null.
int? ruleCutoffMs(String id, DateTime now) => isDateRule(id)
    ? monthsBefore(
        now.toUtc(),
        int.parse(id.substring(_monthsRule.length)),
      ).millisecondsSinceEpoch
    : null;

/// The person a rule is about, else null.
String? rulePerson(String id) =>
    id.startsWith(_personRule) ? id.substring(_personRule.length) : null;

/// What a rule is called on screen and as a folder. A person's rule is named by the server.
String ruleName(String id) {
  if (id == favouritesRule) return 'Favourites';
  if (!id.startsWith(_monthsRule)) return '';
  final n = int.parse(id.substring(_monthsRule.length));
  return n == 1 ? 'Last month' : 'Last $n months';
}

/// The same day [months] months earlier, or that month's last day when it is shorter.
DateTime monthsBefore(DateTime now, int months) {
  final last = DateTime.utc(now.year, now.month - months + 1, 0).day;
  return DateTime.utc(
    now.year,
    now.month - months,
    now.day < last ? now.day : last,
  );
}

/// The part of Immich's search that asks for what an album or a rule holds.
Map<String, Object> searchFilter(String id, DateTime now) {
  if (id == favouritesRule) return <String, Object>{'isFavorite': true};
  if (id.startsWith(_monthsRule)) {
    final months = int.parse(id.substring(_monthsRule.length));
    return <String, Object>{
      'takenAfter': monthsBefore(now.toUtc(), months).toIso8601String(),
    };
  }
  final person = rulePerson(id);
  if (person != null) {
    return <String, Object>{
      'personIds': <String>[person],
    };
  }
  return <String, Object>{
    'albumIds': <String>[id],
  };
}

/// Somebody the server recognises in photos.
class Person {
  const Person({required this.id, required this.name});

  final String id;
  final String name;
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
