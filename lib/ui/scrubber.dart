import 'package:material_ui/material_ui.dart';

import 'timeline_layout.dart';

const List<String> _months = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec', //
];

String monthDayLabel(DateTime d) =>
    '${_months[d.month - 1]} ${d.day}, ${d.year}';

/// A draggable thumb on the right edge that moves the timeline to any day, with a bubble showing
/// the day under the thumb.
class TimelineScrubber extends StatefulWidget {
  const TimelineScrubber({
    super.key,
    required this.controller,
    required this.layout,
  });

  /// The handle is the only place that drags, and this wide and tall: the rest of the edge scrolls.
  static const double touchWidth = 48;

  final ScrollController controller;
  final TimelineLayout layout;

  @override
  State<TimelineScrubber> createState() => _TimelineScrubberState();
}

class _TimelineScrubberState extends State<TimelineScrubber> {
  static const double thumbHeight = TimelineScrubber.touchWidth;
  bool _dragging = false;

  double get _max => widget.controller.hasClients
      ? widget.controller.position.maxScrollExtent
      : 0;

  void _dragTo(double dy, double trackHeight) {
    final usable = trackHeight - thumbHeight;
    if (usable <= 0 || !widget.controller.hasClients) return;
    final fraction = ((dy - thumbHeight / 2) / usable).clamp(0.0, 1.0);
    widget.controller.jumpTo(offsetForFraction(fraction, _max));
  }

  /// A screen reader steps through the days, newest first.
  Widget _named(double offset, Widget handle) {
    final layout = widget.layout;
    if (layout.groups.isEmpty) return handle;
    final at = layout.sectionAt(offset);
    String day(int i) =>
        monthDayLabel(layout.groups[i.clamp(0, layout.groups.length - 1)].day);
    void show(int i) => widget.controller.jumpTo(
      layout.starts[i.clamp(0, layout.groups.length - 1)].clamp(0.0, _max),
    );
    return Semantics(
      container: true,
      slider: true,
      label: 'Timeline position',
      value: day(at),
      increasedValue: day(at + 1),
      decreasedValue: day(at - 1),
      onIncrease: () => show(at + 1),
      onDecrease: () => show(at - 1),
      excludeSemantics: true,
      child: handle,
    );
  }

  /// Where the finger is on the track, which the handle's own position moves along.
  double _onTrack(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global).dy;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final track = box.maxHeight;
        return AnimatedBuilder(
          animation: widget.controller,
          builder: (context, _) {
            final offset = widget.controller.hasClients
                ? widget.controller.offset
                : 0.0;
            final fraction = fractionForOffset(offset, _max);
            final top = fraction * (track - thumbHeight);
            final day = widget.layout.groups.isEmpty
                ? null
                : widget.layout.groups[widget.layout.sectionAt(offset)].day;
            return Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                if (_dragging && day != null)
                  Positioned(
                    right: 30,
                    top: top + 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.inverseSurface,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        monthDayLabel(day),
                        key: const ValueKey<String>('scrubber-label'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onInverseSurface,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  key: const ValueKey<String>('scrubber-handle'),
                  right: 0,
                  top: top,
                  child: _named(
                    offset,
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragStart: (d) {
                        setState(() => _dragging = true);
                        _dragTo(_onTrack(d.globalPosition), track);
                      },
                      onVerticalDragUpdate: (d) =>
                          _dragTo(_onTrack(d.globalPosition), track),
                      onVerticalDragEnd: (_) =>
                          setState(() => _dragging = false),
                      child: SizedBox(
                        width: TimelineScrubber.touchWidth,
                        height: thumbHeight,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            key: const ValueKey<String>('scrubber-thumb'),
                            width: 24,
                            height: thumbHeight,
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.primary
                                  .withValues(alpha: _dragging ? 1 : 0.7),
                              borderRadius: const BorderRadius.horizontal(
                                left: Radius.circular(12),
                              ),
                            ),
                            child: Icon(
                              Icons.unfold_more,
                              size: 18,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
