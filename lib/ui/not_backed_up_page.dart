import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../core/models.dart';
import 'scrubber.dart';
import 'thumbnail_cache.dart';

/// Every device file the server does not have, with the reason for each.
class NotBackedUpPage extends StatelessWidget {
  const NotBackedUpPage({
    super.key,
    required this.controller,
    required this.cache,
  });

  final AppController controller;
  final ThumbnailCache cache;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Not on server')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => FutureBuilder<List<PendingFile>>(
          future: controller.notBackedUp(),
          builder: (context, snapshot) {
            final files = snapshot.data;
            if (files == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return PendingList(files: files, cache: cache);
          },
        ),
      ),
    );
  }
}

class PendingList extends StatelessWidget {
  const PendingList({super.key, required this.files, required this.cache});

  final List<PendingFile> files;
  final ThumbnailCache cache;

  @override
  Widget build(BuildContext context) {
    if (files.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text('Everything on this phone is on your server.'),
        ),
      );
    }
    return SafeArea(
      child: ListView.builder(
        itemCount: files.length,
        itemBuilder: (context, i) {
          final f = files[i];
          return ListTile(
            key: ValueKey<String>('pending-${f.item.key}'),
            leading: SizedBox.square(
              dimension: 48,
              child: _Thumb(item: f.item, cache: cache),
            ),
            title: Text(
              f.item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${f.reason}\n${monthDayLabel(DateTime.fromMillisecondsSinceEpoch(f.item.takenMs))}',
            ),
            isThreeLine: true,
          );
        },
      ),
    );
  }
}

class _Thumb extends StatefulWidget {
  const _Thumb({required this.item, required this.cache});

  final TimelineItem item;
  final ThumbnailCache cache;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  late final ThumbnailTicket _ticket = widget.cache.request(widget.item, 128);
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
