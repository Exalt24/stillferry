import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:stillferry/core/sha1.dart';
import 'package:stillferry_media/stillferry_media.dart';

import 'support/frame_stats.dart';

/// Hashes the same files twice while a spinner animates: once on the UI isolate (the first
/// implementation), once through hashFilesInIsolate. Reports the longest gap between two frames
/// and the frame timings of each variant.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('hashing in an isolate keeps frames coming', (tester) async {
    final items = await MediaStoreClient().page(0, 400);
    final paths = [for (final i in items) i.path];
    expect(
      paths.length,
      greaterThan(200),
      reason: 'push the sample photos first',
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
    );

    Future<Map<String, Object>> measure(
      String name,
      Future<List<String>> Function() work,
    ) async {
      final recorder = FrameRecorder()..start();
      final gaps = <double>[];
      final sw = Stopwatch()..start();
      var last = sw.elapsedMicroseconds;
      var done = false;
      late List<String> sums;
      final job = work().then((v) {
        sums = v;
        done = true;
      });
      while (!done) {
        await tester.pump(const Duration(milliseconds: 16));
        final now = sw.elapsedMicroseconds;
        gaps.add((now - last) / 1000.0);
        last = now;
      }
      await job;
      await tester.pump(const Duration(milliseconds: 100));
      final stats = recorder.stop();
      gaps.sort();
      return <String, Object>{
        'variant': name,
        'files': paths.length,
        'total_ms': (sw.elapsedMilliseconds),
        'frame_gap_ms_max': double.parse(gaps.last.toStringAsFixed(1)),
        'frame_gap_ms_p95': double.parse(
          FrameRecorder.percentile(gaps, 0.95).toStringAsFixed(1),
        ),
        'digest_of_first': sums.first,
        ...stats,
      };
    }

    // UI isolate: every file in one go, as the first implementation did
    final onUi = await measure('ui-isolate', () async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return [for (final p in paths) sha1HexOfFileSync(p)];
    });
    // background isolate, in batches of 24 as the app does
    final inIsolate = await measure('background-isolate', () async {
      final out = <String>[];
      for (var i = 0; i < paths.length; i += 24) {
        final slice = paths.sublist(
          i,
          i + 24 > paths.length ? paths.length : i + 24,
        );
        final r = await hashFilesInIsolate([
          for (var k = 0; k < slice.length; k++) HashJob(k, slice[k]),
        ]);
        out.addAll(r.map((e) => e.checksum));
      }
      return out;
    });
    expect(
      inIsolate['digest_of_first'],
      onUi['digest_of_first'],
      reason: 'both variants compute the same SHA-1',
    );
    binding.reportData = <String, dynamic>{
      'file': 'isolate-hash.json',
      'ui_isolate': onUi,
      'background_isolate': inIsolate,
    };
    expect(
      inIsolate['frame_gap_ms_max']! as double,
      lessThan(onUi['frame_gap_ms_max']! as double),
    );
  }, timeout: const Timeout(Duration(minutes: 10)));
}
