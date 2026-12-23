import 'package:material_ui/material_ui.dart';

import '../core/albums.dart';
import '../core/models.dart';
import '../core/sizes.dart';
import '../keep_controller.dart';
import 'album_page.dart';
import 'thumb.dart';
import 'thumbnail_cache.dart';

/// A picture from the server, by its asset id.
TimelineItem serverPicture(String assetId) => TimelineItem(
  key: 'R$assetId',
  takenMs: 0,
  name: '',
  state: SyncState.remoteOnly,
  remoteId: assetId,
);

/// The person's albums and the ones shared with them.
class AlbumsPage extends StatelessWidget {
  const AlbumsPage({super.key, required this.keep, required this.cache});

  final KeepController keep;
  final ThumbnailCache cache;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Albums'),
          actions: <Widget>[
            IconButton(
              key: const ValueKey<String>('albums-refresh'),
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
              onPressed: keep.loadAlbums,
            ),
          ],
          bottom: const TabBar(
            tabs: <Widget>[
              Tab(text: 'Yours'),
              Tab(text: 'Shared'),
            ],
          ),
        ),
        body: ListenableBuilder(
          listenable: keep,
          builder: (context, _) {
            final all = keep.albums;
            final error = keep.albumsError;
            return Column(
              children: <Widget>[
                if (keep.loadingAlbums) const LinearProgressIndicator(),
                if (error != null)
                  MaterialBanner(
                    content: Semantics(liveRegion: true, child: Text(error)),
                    actions: <Widget>[
                      TextButton(
                        onPressed: keep.loadAlbums,
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                Expanded(
                  child: all == null
                      ? const SizedBox.shrink()
                      : TabBarView(
                          children: <Widget>[
                            _AlbumList(
                              page: this,
                              albums: [
                                for (final a in all)
                                  if (a.owned) a,
                              ],
                              empty: 'No albums yet. Make one in Immich and it shows up here.',
                            ),
                            _AlbumList(
                              page: this,
                              albums: [
                                for (final a in all)
                                  if (!a.owned) a,
                              ],
                              empty: 'Nobody has shared an album with you.',
                            ),
                          ],
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AlbumList extends StatelessWidget {
  const _AlbumList({
    required this.page,
    required this.albums,
    required this.empty,
  });

  final AlbumsPage page;
  final List<Album> albums;
  final String empty;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: page.keep.loadAlbums,
      child: albums.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(32),
              children: <Widget>[Text(empty, textAlign: TextAlign.center)],
            )
          : ListView.builder(
              itemCount: albums.length,
              itemBuilder: (context, i) {
                final album = albums[i];
                final view = page.keep.viewOf(album.id);
                final cover = album.coverId;
                return ListTile(
                  key: ValueKey<String>('album-${album.name}'),
                  leading: SizedBox.square(
                    dimension: 56,
                    child: cover == null
                        ? const Icon(Icons.photo_album_outlined)
                        : AssetThumb(
                            key: ValueKey<String>(cover),
                            item: serverPicture(cover),
                            cache: page.cache,
                            px: 160,
                          ),
                  ),
                  title: Text(album.name),
                  subtitle: Text(
                    view == null
                        ? itemCount(album.count)
                        : '${itemCount(album.count)}, ${formatBytes(view.bytes)} on this phone',
                  ),
                  trailing: view == null
                      ? null
                      : const Icon(Icons.offline_pin, semanticLabel: 'Kept'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AlbumPage(
                        keep: page.keep,
                        cache: page.cache,
                        album: album,
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
