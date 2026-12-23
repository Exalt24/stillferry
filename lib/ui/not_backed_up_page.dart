import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import 'scrubber.dart';
import 'thumb.dart';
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
              child: AssetThumb(item: f.item, cache: cache),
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
