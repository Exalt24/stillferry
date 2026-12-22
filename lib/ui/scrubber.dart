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

  final ScrollController controller;
  final TimelineLayout layout;

  @override
  State<TimelineScrubber> createState() => _TimelineScrubberState();
}

class _TimelineScrubberState extends State<TimelineScrubber> {
  static const double thumbHeight = 44;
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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final track = box.maxHeight;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: (d) {
            setState(() => _dragging = true);
            _dragTo(d.localPosition.dy, track);
          },
          onVerticalDragUpdate: (d) => _dragTo(d.localPosition.dy, track),
          onVerticalDragEnd: (_) => setState(() => _dragging = false),
          child: AnimatedBuilder(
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
                            color: Theme.of(context)
                                .colorScheme
                                .onInverseSurface,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    right: 0,
                    top: top,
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
                ],
              );
            },
          ),
        );
      },
    );
  }
}
