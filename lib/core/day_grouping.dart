import 'models.dart';

/// All timeline items of one calendar day, newest first.
class DayGroup {
  const DayGroup(this.day, this.items);

  /// Midnight of the day in the viewer's time zone.
  final DateTime day;
  final List<TimelineItem> items;
}

/// Calendar day of a capture time in the zone `toLocal` converts to.
DateTime dayOf(int ms, {DateTime Function(int ms)? toLocal}) {
  final d = toLocal != null
      ? toLocal(ms)
      : DateTime.fromMillisecondsSinceEpoch(ms);
  return DateTime(d.year, d.month, d.day);
}

/// Groups items by capture day. Days run newest first, and inside a day the newest photo comes first,
/// with the key as a tie break so the order never depends on the input order.
List<DayGroup> groupByDay(
  Iterable<TimelineItem> items, {
  DateTime Function(int ms)? toLocal,
}) {
  final byDay = <DateTime, List<TimelineItem>>{};
  for (final item in items) {
    byDay
        .putIfAbsent(
          dayOf(item.takenMs, toLocal: toLocal),
          () => <TimelineItem>[],
        )
        .add(item);
  }
  final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
  return <DayGroup>[
    for (final day in days)
      DayGroup(
        day,
        byDay[day]!..sort((a, b) {
          final byTime = b.takenMs.compareTo(a.takenMs);
          return byTime != 0 ? byTime : a.key.compareTo(b.key);
        }),
      ),
  ];
}

/// Merges device photos and server photos into timeline items by checksum.
///
/// A device photo whose checksum is on the server is [SyncState.both]; one without a checksum yet or
/// with one the server lacks is [SyncState.localOnly]; a server photo no device photo matches is
/// [SyncState.remoteOnly]. Two device photos with identical content share one server copy and both
/// show as [SyncState.both].
List<TimelineItem> mergeTimeline(
  Iterable<LocalAsset> local,
  Iterable<RemoteAsset> remote,
) {
  final remoteByChecksum = <String, RemoteAsset>{
    for (final r in remote) r.checksum: r,
  };
  final localChecksums = <String>{};
  final out = <TimelineItem>[];
  for (final l in local) {
    final c = l.checksum;
    if (c != null) localChecksums.add(c);
    final match = c == null ? null : remoteByChecksum[c];
    out.add(
      TimelineItem(
        key: 'L${l.id}',
        takenMs: l.takenMs,
        name: l.name,
        state: match == null ? SyncState.localOnly : SyncState.both,
        localId: l.id,
        remoteId: match?.remoteId,
        checksum: c,
        video: l.mime.startsWith('video/'),
      ),
    );
  }
  for (final r in remoteByChecksum.values) {
    if (localChecksums.contains(r.checksum)) continue;
    out.add(
      TimelineItem(
        key: 'R${r.remoteId}',
        takenMs: r.takenMs,
        name: r.name,
        state: SyncState.remoteOnly,
        remoteId: r.remoteId,
        checksum: r.checksum,
        video: r.video,
      ),
    );
  }
  return out;
}
