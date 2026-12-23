/// "Back up only from a date onward". The chosen day is stored as text, so it stays the same calendar
/// day when the phone changes time zone; a file counts from that day's local midnight.
library;

import 'models.dart';

String formatSinceDay(DateTime day) =>
    '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

/// The stored day, or null (everything) when nothing valid is stored.
DateTime? parseSinceDay(String? stored) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(stored ?? '');
  if (m == null) return null;
  return DateTime(
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
  );
}

/// The earliest capture time that is backed up; 0 takes everything.
int cutoffMsOf(DateTime? since) => since?.millisecondsSinceEpoch ?? 0;

/// Device files older than the cutoff that the server does not hold: the ones the setting leaves out.
/// An older file the server already has is not left out of anything.
int countLeftOut(
  Iterable<LocalAsset> local,
  Set<String> remoteChecksums,
  int cutoffMs,
) => local
    .where(
      (a) =>
          a.takenMs < cutoffMs &&
          (a.checksum == null || !remoteChecksums.contains(a.checksum)),
    )
    .length;

/// Empty when nothing is left out, else a sentence that starts with a space, ready to append.
String leftOutNote(int count) => count == 0
    ? ''
    : count == 1
    ? ' 1 older file is left out.'
    : ' $count older files are left out.';
