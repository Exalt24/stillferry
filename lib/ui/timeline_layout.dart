import '../core/day_grouping.dart';

/// Geometry of the day grouped grid, worked out from the data alone so the scrubber can jump to a
/// day without laying anything out first. The widget tree uses the same numbers.
class TimelineLayout {
  TimelineLayout({
    required this.groups,
    required this.columns,
    required this.width,
    this.headerHeight = 44,
    this.spacing = 2,
  }) {
    cell = (width - (columns - 1) * spacing) / columns;
    var offset = 0.0;
    for (final g in groups) {
      starts.add(offset);
      offset += headerHeight + gridHeight(g.items.length);
    }
    totalExtent = offset;
  }

  final List<DayGroup> groups;
  final int columns;
  final double width;
  final double headerHeight;
  final double spacing;

  late final double cell;
  final List<double> starts = <double>[];
  late final double totalExtent;

  double gridHeight(int count) {
    if (count == 0) return 0;
    final rows = (count + columns - 1) ~/ columns;
    return rows * cell + (rows - 1) * spacing;
  }

  /// Index of the day group that covers scroll offset `offset` (clamped into range).
  int sectionAt(double offset) {
    if (groups.isEmpty) return 0;
    var lo = 0;
    var hi = groups.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (starts[mid] <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }
}

/// Scroll offset for a scrubber position, `fraction` of the track from the top.
double offsetForFraction(double fraction, double maxScrollExtent) =>
    fraction.clamp(0.0, 1.0) * maxScrollExtent;

/// Scrubber position for a scroll offset.
double fractionForOffset(double offset, double maxScrollExtent) =>
    maxScrollExtent <= 0 ? 0.0 : (offset / maxScrollExtent).clamp(0.0, 1.0);
