import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/ui/thumbnail_cache.dart';
import 'package:stillferry/ui/timeline_layout.dart';
import 'package:stillferry/ui/timeline_view.dart';

import '../support/fakes.dart';

void main() {
  group('offset and fraction', () {
    test('are inverses on the track and clamp outside it', () {
      for (final f in [0.0, 0.25, 0.5, 1.0]) {
        expect(
          fractionForOffset(offsetForFraction(f, 8000), 8000),
          closeTo(f, 1e-9),
        );
      }
      expect(offsetForFraction(-1, 500), 0);
      expect(offsetForFraction(2, 500), 500);
      expect(fractionForOffset(900, 500), 1);
      expect(fractionForOffset(-5, 500), 0);
      expect(fractionForOffset(10, 0), 0);
    });
  });

  group('TimelineLayout', () {
    test('section starts add up header and grid heights', () {
      final groups = sampleGroups(3, 9); // 3 rows of 4 per day (9 photos)
      final l = TimelineLayout(
        groups: groups,
        columns: 4,
        width: 400,
        headerHeight: 40,
        spacing: 2,
      );
      expect(l.cell, closeTo((400 - 6) / 4, 1e-9));
      final grid = 3 * l.cell + 2 * 2;
      expect(l.starts, [0, 40 + grid, 2 * (40 + grid)]);
      expect(l.totalExtent, closeTo(3 * (40 + grid), 1e-9));
    });

    test('sectionAt picks the group that covers an offset, first and last included', () {
      final l = TimelineLayout(
        groups: sampleGroups(5, 8),
        columns: 4,
        width: 400,
        headerHeight: 40,
        spacing: 2,
      );
      expect(l.sectionAt(-10), 0);
      expect(l.sectionAt(0), 0);
      for (var i = 0; i < 5; i++) {
        expect(l.sectionAt(l.starts[i]), i);
        expect(l.sectionAt(l.starts[i] + 1), i);
        if (i > 0) expect(l.sectionAt(l.starts[i] - 0.01), i - 1);
      }
      expect(l.sectionAt(1e9), 4);
    });

    test('an empty timeline has no extent', () {
      final l = TimelineLayout(groups: const [], columns: 4, width: 400);
      expect(l.totalExtent, 0);
      expect(l.sectionAt(10), 0);
    });

    testWidgets(
      'property: the computed extent matches the real laid out scroll extent',
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        for (var seed = 0; seed < 12; seed++) {
          final rng = Random(seed);
          final groups = sampleGroups(1 + rng.nextInt(8), 1 + rng.nextInt(23));
          final controller = ScrollController();
          final cols = 3 + rng.nextInt(3);
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey<int>(seed),
              home: Scaffold(
                body: TimelineView(
                  groups: groups,
                  cache: ThumbnailCache(
                    source: TinyPngSource(),
                    options: CacheOptions.bounded,
                  ),
                  columns: cols,
                  controller: controller,
                ),
              ),
            ),
          );
          await tester.pump();
          final layout = TimelineLayout(
            groups: groups,
            columns: cols,
            width: 400,
          );
          // a timeline shorter than the viewport cannot scroll; otherwise the extents must agree
          final viewport = controller.position.viewportDimension;
          final expectedMax = layout.totalExtent > viewport
              ? layout.totalExtent - viewport
              : 0.0;
          expect(
            controller.position.maxScrollExtent,
            closeTo(expectedMax, 0.5),
            reason: 'seed $seed',
          );
        }
      },
    );
  });
}
