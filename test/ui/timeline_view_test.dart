import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/day_grouping.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/ui/scrubber.dart';
import 'package:stillferry/ui/thumbnail_cache.dart';
import 'package:stillferry/ui/timeline_layout.dart';
import 'package:stillferry/ui/timeline_view.dart';

import '../support/fakes.dart';

Future<ScrollController> pumpTimeline(
  WidgetTester tester,
  List<DayGroup> groups,
  TinyPngSource src,
) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TimelineView(
          groups: groups,
          cache: ThumbnailCache(source: src, options: CacheOptions.bounded),
          controller: controller,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return controller;
}

void main() {
  testWidgets('builds only the tiles near the viewport out of thousands', (
    tester,
  ) async {
    final groups = sampleGroups(150, 20); // 3000 photos
    final src = TinyPngSource();
    await pumpTimeline(tester, groups, src);
    final built = tester.widgetList(find.byType(PhotoTile)).length;
    expect(built, greaterThan(0));
    expect(
      built,
      lessThan(120),
      reason: 'a virtualised grid builds a screenful, not 3000 tiles',
    );
    expect(src.loads, lessThan(250));
  });

  testWidgets(
    'the header of the day being read stays pinned at the top while scrolling',
    (tester) async {
      final groups = sampleGroups(6, 40);
      final src = TinyPngSource();
      final controller = await pumpTimeline(tester, groups, src);
      final layout = TimelineLayout(groups: groups, columns: 4, width: 400);
      controller.jumpTo(layout.starts[2] + 300); // inside day 3's grid
      await tester.pump();
      final label = monthDayLabel(groups[2].day);
      final header = find.textContaining(label);
      expect(header, findsOneWidget);
      final top = tester
          .getTopLeft(
            find.ancestor(of: header, matching: find.byType(Container)).first,
          )
          .dy;
      expect(
        top,
        lessThan(2),
        reason: 'the header sits at the top of the viewport',
      );
      expect(
        find.textContaining(monthDayLabel(groups[1].day)),
        findsNothing,
        reason: 'the previous day is off screen',
      );
    },
  );

  testWidgets('each tile shows the badge of where its photo lives', (
    tester,
  ) async {
    final mixed = groupByDay([
      const TimelineItem(
        key: 'a',
        takenMs: 3,
        name: 'a',
        state: SyncState.localOnly,
        localId: 1,
      ),
      const TimelineItem(
        key: 'b',
        takenMs: 2,
        name: 'b',
        state: SyncState.both,
        localId: 2,
        remoteId: 'r',
      ),
      const TimelineItem(
        key: 'c',
        takenMs: 1,
        name: 'c',
        state: SyncState.remoteOnly,
        remoteId: 'r2',
      ),
    ]);
    await pumpTimeline(tester, mixed, TinyPngSource());
    expect(
      find.byKey(const ValueKey<String>('badge-localOnly')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('badge-both')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('badge-remoteOnly')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('c, on the server only'), findsOneWidget);
  });

  testWidgets(
    'dragging the scrubber thumb to the bottom scrolls to the last day, with a label while held',
    (tester) async {
      final groups = sampleGroups(30, 12);
      final controller = await pumpTimeline(tester, groups, TinyPngSource());
      expect(controller.offset, 0);
      final thumb = find.byKey(const ValueKey<String>('scrubber-thumb'));
      final start = tester.getCenter(thumb);
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.touch,
      );
      await gesture.moveTo(Offset(start.dx, 800));
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('scrubber-label')),
        findsOneWidget,
      );
      await gesture.up();
      await tester.pump();
      expect(
        controller.offset,
        closeTo(controller.position.maxScrollExtent, 1),
      );
      expect(
        find.byKey(const ValueKey<String>('scrubber-label')),
        findsNothing,
        reason: 'the bubble goes away on release',
      );
    },
  );

  testWidgets('the scrubber label names the day under the thumb at mid track', (
    tester,
  ) async {
    final groups = sampleGroups(60, 8);
    final controller = await pumpTimeline(tester, groups, TinyPngSource());
    final layout = TimelineLayout(groups: groups, columns: 4, width: 400);
    final thumb = find.byKey(const ValueKey<String>('scrubber-thumb'));
    final start = tester.getCenter(thumb);
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(Offset(start.dx, 400));
    await tester.pump();
    final expectedDay = groups[layout.sectionAt(controller.offset)].day;
    final label = tester
        .widget<Text>(find.byKey(const ValueKey<String>('scrubber-label')))
        .data;
    expect(label, monthDayLabel(expectedDay));
    await gesture.up();
  });

  test('monthDayLabel is month, day, year', () {
    expect(monthDayLabel(DateTime(2026, 12, 6)), 'Dec 6, 2026');
    expect(monthDayLabel(DateTime(2025, 1, 31)), 'Jan 31, 2025');
  });
}
