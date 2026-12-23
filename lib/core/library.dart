/// Whether a new address or key still shows the library the kept list was made from.
library;

import 'albums.dart';
import 'keep_engine.dart';

/// The account id decides when both sides have one. A key without `user.read` gives none, and then
/// every kept album has to be listed by the new server with the same owner, at least one of them the
/// person's own: album ids are not reused between libraries. Rules alone prove nothing.
bool sameLibrary({
  required String? oldUserId,
  required String? newUserId,
  required List<KeptAlbum> kept,
  required List<Album> seen,
}) {
  if (oldUserId != null && newUserId != null) return oldUserId == newUserId;
  final albums = [
    for (final a in kept)
      if (!isRule(a.id)) a,
  ];
  return albums.any((a) => a.owned) &&
      albums.every((k) => seen.any((s) => s.id == k.id && s.owned == k.owned));
}
