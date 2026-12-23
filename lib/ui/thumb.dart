import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import 'thumbnail_cache.dart';

/// One cell's picture, asked for when it appears and given up when it leaves.
class AssetThumb extends StatefulWidget {
  const AssetThumb({
    super.key,
    required this.item,
    required this.cache,
    this.px = 128,
  });

  final TimelineItem item;
  final ThumbnailCache cache;

  /// The size asked for, in pixels.
  final int px;

  @override
  State<AssetThumb> createState() => _ThumbState();
}

class _ThumbState extends State<AssetThumb> {
  late final ThumbnailTicket _ticket = widget.cache.request(
    widget.item,
    widget.px,
  );
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _ticket.future.then((b) {
      if (mounted && b != null) setState(() => _bytes = b);
    });
  }

  @override
  void dispose() {
    _ticket.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    return bytes == null
        ? ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
          )
        : Image.memory(bytes, fit: BoxFit.cover, excludeFromSemantics: true);
  }
}
