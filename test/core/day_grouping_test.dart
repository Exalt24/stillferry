import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/day_grouping.dart';
import 'package:stillferry/core/models.dart';

import '../support/fakes.dart';

DateTime plus8(int ms) => DateTime.fromMillisecondsSinceEpoch(
  ms,
  isUtc: true,
).add(const Duration(hours: 8));

TimelineItem item(
  String key,
  int ms, {
  SyncState state = SyncState.localOnly,
}) => TimelineItem(key: key, takenMs: ms, name: key, state: state);

int utcMs(int y, int m, int d, int h, [int min = 0]) =>
    DateTime.utc(y, m, d, h, min).millisecondsSinceEpoch;

void main() {
  group('groupByDay', () {
    test('puts photos of one calendar day together, newest day first', () {
      final groups = groupByDay([
        item('a', utcMs(2026, 12, 1, 1)),
        item('b', utcMs(2026, 12, 3, 1)),
        item('c', utcMs(2026, 12, 1, 5)),
      ], toLocal: plus8);
      expect(groups.map((g) => g.day), [
        DateTime(2026, 12, 3),
        DateTime(2026, 12, 1),
      ]);
      expect(groups[1].items.map((i) => i.key), ['c', 'a']);
    });

    test('splits at local midnight, not at UTC midnight', () {
      // 15:59 UTC is 23:59 at +8, 16:00 UTC is 00:00 the next day.
      final groups = groupByDay([
        item('late', utcMs(2026, 12, 1, 15, 59)),
        item('early', utcMs(2026, 12, 1, 16, 0)),
      ], toLocal: plus8);
      expect(groups.length, 2);
      expect(groups.first.items.single.key, 'early');
      expect(groups.last.items.single.key, 'late');
    });

    test('breaks ties by key so input order never matters', () {
      final t = utcMs(2026, 12, 1, 3);
      final one = groupByDay([item('b', t), item('a', t)], toLocal: plus8);
      final two = groupByDay([item('a', t), item('b', t)], toLocal: plus8);
      expect(one.single.items.map((i) => i.key), ['a', 'b']);
      expect(two.single.items.map((i) => i.key), ['a', 'b']);
    });

    test('an empty library has no groups', () {
      expect(groupByDay(const <TimelineItem>[]), isEmpty);
    });

    test('property: every item lands in exactly one group of its own day, in order', () {
      for (var seed = 0; seed < 300; seed++) {
        final rng = Random(seed);
        final n = rng.nextInt(60);
        final base = utcMs(2026, 6, 1, 0);
        final items = <TimelineItem>[
          for (var i = 0; i < n; i++)
            item('k$i', base + rng.nextInt(40 * 24 * 3600) * 1000),
        ];
        final shuffled = [...items]..shuffle(rng);
        final groups = groupByDay(shuffled, toLocal: plus8);
        final flat = [for (final g in groups) ...g.items];
        expect(flat.length, n, reason: 'seed $seed');
        expect(
          flat.map((i) => i.key).toSet(),
          items.map((i) => i.key).toSet(),
          reason: 'seed $seed',
        );
        for (var gi = 0; gi < groups.length; gi++) {
          final g = groups[gi];
          expect(g.items, isNotEmpty);
          for (final it in g.items) {
            expect(
              dayOf(it.takenMs, toLocal: plus8),
              g.day,
              reason: 'seed $seed',
            );
          }
          for (var i = 1; i < g.items.length; i++) {
            expect(
              g.items[i - 1].takenMs >= g.items[i].takenMs,
              isTrue,
              reason: 'seed $seed within day',
            );
          }
          if (gi > 0) {
            expect(
              groups[gi - 1].day.isAfter(g.day),
              isTrue,
              reason: 'seed $seed days strictly descending',
            );
          }
        }
        final again = groupByDay(items, toLocal: plus8);
        expect(
          [for (final g in again) ...g.items.map((i) => i.key)],
          flat.map((i) => i.key).toList(),
          reason: 'seed $seed order independent of input',
        );
      }
    });
  });

  group('mergeTimeline', () {
    test(
      'marks a photo the server has as both and a missing one as local only',
      () {
        final merged = mergeTimeline(
          [
            localAsset(1, checksum: 'aa'),
            localAsset(2, checksum: 'bb'),
            localAsset(3),
          ],
          [
            const RemoteAsset(
              remoteId: 'r1',
              checksum: 'aa',
              name: 'x',
              takenMs: 5,
            ),
          ],
        );
        final byKey = {for (final i in merged) i.key: i};
        expect(byKey['L1']!.state, SyncState.both);
        expect(byKey['L1']!.remoteId, 'r1');
        expect(byKey['L2']!.state, SyncState.localOnly);
        expect(byKey['L3']!.state, SyncState.localOnly);
        expect(merged.length, 3);
      },
    );

    test('lists a server photo with no device match as remote only', () {
      final merged = mergeTimeline(
        [localAsset(1, checksum: 'aa')],
        [
          const RemoteAsset(
            remoteId: 'r9',
            checksum: 'zz',
            name: 'srv.jpg',
            takenMs: 7,
          ),
        ],
      );
      expect(
        merged.where((i) => i.state == SyncState.remoteOnly).single.remoteId,
        'r9',
      );
    });

    test('two device files with the same content share one server photo and both show as both', () {
      final merged = mergeTimeline(
        [localAsset(1, checksum: 'aa'), localAsset(2, checksum: 'aa')],
        [
          const RemoteAsset(
            remoteId: 'r1',
            checksum: 'aa',
            name: 'x',
            takenMs: 5,
          ),
        ],
      );
      expect(merged.map((i) => i.state), [SyncState.both, SyncState.both]);
    });

    test('property: states agree with the checksum sets', () {
      for (var seed = 0; seed < 300; seed++) {
        final rng = Random(seed);
        String? cs() => rng.nextInt(6) == 0 ? null : 'c${rng.nextInt(25)}';
        final nLocal = rng.nextInt(40);
        final nRemote = rng.nextInt(30);
        final local = [
          for (var i = 0; i < nLocal; i++) localAsset(i, checksum: cs()),
        ];
        final remote = {for (var i = 0; i < nRemote; i++) 'c${rng.nextInt(25)}'}
            .map(
              (c) => RemoteAsset(
                remoteId: 'r$c',
                checksum: c,
                name: c,
                takenMs: 1,
              ),
            )
            .toList();
        final merged = mergeTimeline(local, remote);
        final remoteSet = remote.map((r) => r.checksum).toSet();
        final localSet = {
          for (final l in local)
            if (l.checksum != null) l.checksum!,
        };
        for (final i in merged) {
          if (i.localId != null) {
            final c = i.checksum;
            expect(
              i.state,
              c != null && remoteSet.contains(c)
                  ? SyncState.both
                  : SyncState.localOnly,
              reason: 'seed $seed',
            );
          } else {
            expect(i.state, SyncState.remoteOnly);
            expect(
              localSet.contains(i.checksum),
              isFalse,
              reason: 'seed $seed',
            );
          }
        }
        expect(merged.where((i) => i.localId != null).length, local.length);
        expect(
          merged.where((i) => i.localId == null).length,
          remoteSet.difference(localSet).length,
          reason: 'seed $seed',
        );
      }
    });
  });
}
