import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/day_grouping.dart';
import '../core/models.dart';
import '../core/sizes.dart';
import 'scrubber.dart';
import 'thumbnail_cache.dart';
import 'timeline_layout.dart';

/// The photo grid: one pinned header per day, a lazily built grid under it, and a scrubber.
class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.groups,
    required this.cache,
    this.columns,
    this.controller,
  });

  final List<DayGroup> groups;
  final ThumbnailCache cache;

  /// Null picks as many as fit at about 100 logical pixels each: 4 on a phone, more when turned.
  final int? columns;
  final ScrollController? controller;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView> {
  late final ScrollController _controller =
      widget.controller ?? ScrollController();

  @override
  void dispose() {
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final columns = widget.columns ?? (box.maxWidth ~/ 100).clamp(3, 10);
        final header = (MediaQuery.textScalerOf(context).scale(14) * 1.5 + 16)
            .clamp(44.0, 96.0);
        final layout = TimelineLayout(
          groups: widget.groups,
          columns: columns,
          width: box.maxWidth,
          headerHeight: header,
        );
        final tilePx = (layout.cell * dpr).ceil();
        return Stack(
          children: <Widget>[
            CustomScrollView(
              key: const ValueKey<String>('timeline-scroll'),
              controller: _controller,
              slivers: <Widget>[
                for (final g in widget.groups)
                  SliverMainAxisGroup(
                    slivers: <Widget>[
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _DayHeader(
                          g.day,
                          g.items.length,
                          layout.headerHeight,
                        ),
                      ),
                      SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisSpacing: layout.spacing,
                          crossAxisSpacing: layout.spacing,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => PhotoTile(
                            key: ValueKey<String>(g.items[i].key),
                            item: g.items[i],
                            cache: widget.cache,
                            tilePx: tilePx,
                          ),
                          childCount: g.items.length,
                          addAutomaticKeepAlives: false,
                          addRepaintBoundaries: true,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: TimelineScrubber.touchWidth,
              child: TimelineScrubber(controller: _controller, layout: layout),
            ),
          ],
        );
      },
    );
  }
}

class _DayHeader extends SliverPersistentHeaderDelegate {
  _DayHeader(this.day, this.count, this.height);

  final DateTime day;
  final int count;
  final double height;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.96),
      child: Semantics(
        header: true,
        child: Text(
          '${monthDayLabel(day)}   ${itemCount(count)}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_DayHeader old) =>
      old.day != day || old.count != count || old.height != height;
}

/// One cell: the thumbnail, loaded when the cell appears and given up when it scrolls away, with
/// a small badge for where the photo lives.
class PhotoTile extends StatefulWidget {
  const PhotoTile({
    super.key,
    required this.item,
    required this.cache,
    required this.tilePx,
  });

  final TimelineItem item;
  final ThumbnailCache cache;
  final int tilePx;

  @override
  State<PhotoTile> createState() => _PhotoTileState();
}

class _PhotoTileState extends State<PhotoTile> {
  Uint8List? _bytes;
  ThumbnailTicket? _ticket;

  @override
  void initState() {
    super.initState();
    _bytes = widget.cache.peek(widget.item, widget.tilePx);
    if (_bytes == null) {
      _ticket = widget.cache.request(widget.item, widget.tilePx);
      unawaited(
        _ticket!.future.then((b) {
          if (mounted && b != null) setState(() => _bytes = b);
        }),
      );
    }
  }

  @override
  void dispose() {
    _ticket?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final decodeWidth = widget.cache.options.decodeAtTileSize
        ? widget.tilePx
        : null;
    return Semantics(
      label:
          '${widget.item.name}, ${widget.item.video ? 'video, ' : ''}${stateLabel(widget.item.state)}',
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (bytes == null)
            ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
            )
          else
            Image.memory(
              bytes,
              fit: BoxFit.cover,
              cacheWidth: decodeWidth,
              gaplessPlayback: true,
            ),
          if (widget.item.video)
            const Positioned(
              left: 4,
              top: 4,
              child: Icon(
                Icons.play_circle_fill,
                size: 22,
                color: Colors.white,
                shadows: <Shadow>[Shadow(blurRadius: 4)],
              ),
            ),
          Positioned(
            right: 4,
            bottom: 4,
            child: StateBadge(state: widget.item.state),
          ),
        ],
      ),
    );
  }
}

String stateLabel(SyncState s) => switch (s) {
  SyncState.localOnly => 'on this phone only',
  SyncState.remoteOnly => 'on the server only',
  SyncState.both => 'on the phone and the server',
};

class StateBadge extends StatelessWidget {
  const StateBadge({super.key, required this.state});

  final SyncState state;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (state) {
      SyncState.localOnly => (Icons.phone_android, const Color(0xFF5F6368)),
      SyncState.remoteOnly => (Icons.cloud_outlined, const Color(0xFF1A73E8)),
      SyncState.both => (Icons.cloud_done, const Color(0xFF188038)),
    };
    return Container(
      key: ValueKey<String>('badge-${state.name}'),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Icon(icon, size: 12, color: Colors.white),
    );
  }
}
