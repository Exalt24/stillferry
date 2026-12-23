import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/data/app_db.dart';
import 'package:stillferry/ui/app.dart';
import 'package:stillferry/ui/backup_page.dart';
import 'package:stillferry/ui/thumbnail_cache.dart';
import 'package:stillferry/ui/timeline_view.dart';
import 'package:stillferry_media/stillferry_media.dart';

import 'support/frame_stats.dart';

/// Flings through the whole timeline of the real device library and reports frame timings.
/// Needs the sample photos pushed (tools/push_photos.py) and Photos permission granted (adb shell pm grant).
/// Run: flutter drive --profile --driver=test_driver/perf_driver.dart --target=integration_test/scroll_perf_test.dart
///      -d emulator-5554 --dart-define=CACHE_MODE=naive|bounded
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('fling through every photo', (tester) async {
    final dbFile =
        '${Directory.systemTemp.path}/scroll_perf_${DateTime.now().microsecondsSinceEpoch}.db';
    final db = await AppDb.open(path: dbFile);
    final media = MediaStoreClient();
    final controller = AppController(db: db, media: media);
    // The timeline lives on the backup screen, which shows it only while backup is on.
    await db.putSetting(SettingKeys.backupOn, '1');
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.light),
        home: BackupPage(
          controller: controller,
          cache: ThumbnailCache(
            source: DeviceAndServerThumbnails(media: media),
            options: CacheOptions.fromBuild(),
          ),
        ),
      ),
    );
    await controller.start();
    // scan and hash first, so the measured part is scrolling alone
    final deadline = DateTime.now().add(const Duration(minutes: 6));
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 250));
      if (controller.gate == Gate.ready &&
          controller.counts.device > 0 &&
          controller.counts.hashed == controller.counts.device &&
          !controller.hashing) {
        break;
      }
    }
    final photos = controller.counts.device;
    expect(photos, greaterThan(1000), reason: 'push the sample photos first');
    await tester.pump(const Duration(seconds: 2));

    final scroll = find.byKey(const ValueKey<String>('timeline-scroll'));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: scroll, matching: find.byType(Scrollable)),
        )
        .position;
    final recorder = FrameRecorder()..start();
    final watch = Stopwatch()..start();
    var flings = 0;
    // Share of visible tiles that show a picture (not the grey placeholder) 300 ms into each fling.
    final filled = <double>[];
    void sampleFill() {
      final tiles = find.byType(PhotoTile).evaluate().length;
      final withImage = find
          .descendant(of: find.byType(PhotoTile), matching: find.byType(Image))
          .evaluate()
          .length;
      if (tiles > 0) filled.add(withImage / tiles);
    }

    // down to the oldest photo, then back to the top
    while (position.pixels < position.maxScrollExtent - 1 && flings < 400) {
      await tester.fling(scroll, const Offset(0, -700), 5000);
      await tester.pump(const Duration(milliseconds: 300));
      sampleFill();
      flings++;
    }
    final downFlings = flings;
    while (position.pixels > 1 && flings < 800) {
      await tester.fling(scroll, const Offset(0, 700), 5000);
      await tester.pump(const Duration(milliseconds: 300));
      sampleFill();
      flings++;
    }
    watch.stop();
    final stats = recorder.stop();
    binding.reportData = <String, dynamic>{
      'file': 'scroll-perf-${BuildConfig.cacheMode}.json',
      'cache_mode': BuildConfig.cacheMode,
      'photos': photos,
      'flings_down': downFlings,
      'flings_total': flings,
      'tiles_with_picture_percent_mean': double.parse(
        (100 * filled.reduce((a, b) => a + b) / filled.length).toStringAsFixed(
          1,
        ),
      ),
      'tiles_with_picture_percent_min': double.parse(
        (100 * (filled.toList()..sort()).first).toStringAsFixed(1),
      ),
      'scroll_seconds': double.parse(
        (watch.elapsedMilliseconds / 1000).toStringAsFixed(1),
      ),
      'process_max_rss_mb': double.parse(
        (ProcessInfo.maxRss / (1024 * 1024)).toStringAsFixed(1),
      ),
      'process_rss_mb_at_end': double.parse(
        (ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(1),
      ),
      ...stats,
    };
    controller.dispose();
    await db.close();
  }, timeout: const Timeout(Duration(minutes: 20)));
}
