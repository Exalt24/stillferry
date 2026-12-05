import 'package:flutter/scheduler.dart';

/// Collects the engine's frame timings while a test runs and summarises them.
class FrameRecorder {
  final List<FrameTiming> _frames = <FrameTiming>[];

  void _on(List<FrameTiming> t) => _frames.addAll(t);

  void start() {
    _frames.clear();
    SchedulerBinding.instance.addTimingsCallback(_on);
  }

  Map<String, Object> stop({double budgetMs = 1000 / 60}) {
    SchedulerBinding.instance.removeTimingsCallback(_on);
    return summarise(_frames, budgetMs: budgetMs);
  }

  static double _ms(Duration d) => d.inMicroseconds / 1000.0;

  static double percentile(List<double> sorted, double p) {
    if (sorted.isEmpty) return 0;
    final rank = p * (sorted.length - 1);
    final lo = rank.floor();
    final hi = rank.ceil();
    return sorted[lo] + (sorted[hi] - sorted[lo]) * (rank - lo);
  }

  static Map<String, Object> summarise(
    List<FrameTiming> frames, {
    required double budgetMs,
  }) {
    final build = frames.map((f) => _ms(f.buildDuration)).toList()..sort();
    final raster = frames.map((f) => _ms(f.rasterDuration)).toList()..sort();
    final span = frames.map((f) => _ms(f.totalSpan)).toList()..sort();
    final jankyBuild = frames
        .where((f) => _ms(f.buildDuration) > budgetMs)
        .length;
    final jankyRaster = frames
        .where((f) => _ms(f.rasterDuration) > budgetMs)
        .length;
    final jankyEither = frames
        .where(
          (f) =>
              _ms(f.buildDuration) > budgetMs ||
              _ms(f.rasterDuration) > budgetMs,
        )
        .length;
    double pct(int n) => frames.isEmpty
        ? 0
        : double.parse((100.0 * n / frames.length).toStringAsFixed(2));
    double r(double v) => double.parse(v.toStringAsFixed(2));
    return <String, Object>{
      'frames': frames.length,
      'budget_ms': r(budgetMs),
      'build_ms_p50': r(percentile(build, 0.50)),
      'build_ms_p95': r(percentile(build, 0.95)),
      'build_ms_p99': r(percentile(build, 0.99)),
      'build_ms_max': r(build.isEmpty ? 0 : build.last),
      'raster_ms_p50': r(percentile(raster, 0.50)),
      'raster_ms_p95': r(percentile(raster, 0.95)),
      'raster_ms_max': r(raster.isEmpty ? 0 : raster.last),
      'total_span_ms_p95': r(percentile(span, 0.95)),
      'janky_build_percent': pct(jankyBuild),
      'janky_raster_percent': pct(jankyRaster),
      'janky_frame_percent': pct(jankyEither),
    };
  }
}
