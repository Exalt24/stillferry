import 'package:material_ui/material_ui.dart';

import '../core/albums.dart';
import '../core/models.dart';
import '../core/sizes.dart';
import '../core/upload_engine.dart';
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

/// A picture already on the phone, by its media library id.
TimelineItem devicePicture(int mediaId) => TimelineItem(
  key: 'L$mediaId',
  takenMs: 0,
  name: '',
  state: SyncState.both,
  localId: mediaId,
);

/// The person's albums, the ones shared with them, and the keep rules.
class AlbumsPage extends StatefulWidget {
  const AlbumsPage({super.key, required this.keep, required this.cache});

  final KeepController keep;
  final ThumbnailCache cache;

  @override
  State<AlbumsPage> createState() => _AlbumsPageState();
}

class _AlbumsPageState extends State<AlbumsPage> {
  final TextEditingController _search = TextEditingController();

  KeepController get keep => widget.keep;
  ThumbnailCache get cache => widget.cache;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: ListenableBuilder(
        listenable: keep,
        builder: (context, _) => _scaffold(context),
      ),
    );
  }

  Widget _scaffold(BuildContext context) {
    final all = keep.albums;
    final error = keep.albumsError;
    return Scaffold(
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
        // With no answer from the server there are no lists to switch between.
        bottom: all == null
            ? null
            : const TabBar(
                tabs: <Widget>[
                  Tab(text: 'Yours'),
                  Tab(text: 'Shared'),
                  Tab(text: 'Rules'),
                ],
              ),
      ),
      body: Column(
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
            // With no answer from the server yet, what is on the phone is still there to see.
            child: all == null
                ? _OnThisPhone(page: widget)
                : TabBarView(
                    children: <Widget>[
                      _AlbumList(
                        page: widget,
                        search: _search,
                        albums: [
                          for (final a in all)
                            if (a.owned) a,
                        ],
                        empty: 'No albums yet. Make one in Immich and it shows up here.',
                      ),
                      _AlbumList(
                        page: widget,
                        search: _search,
                        albums: [
                          for (final a in all)
                            if (!a.owned) a,
                        ],
                        empty: 'Nobody has shared an album with you.',
                      ),
                      RulesList(keep: keep, cache: cache),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _OnThisPhone extends StatelessWidget {
  const _OnThisPhone({required this.page});

  final AlbumsPage page;

  @override
  Widget build(BuildContext context) {
    final kept = page.keep.kept;
    if (kept.isEmpty) return const SizedBox.shrink();
    return ListView(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Semantics(
            header: true,
            child: Text(
              'On this phone',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
        ),
        for (final v in kept)
          ListTile(
            key: ValueKey<String>('offline-${v.album.name}'),
            leading: const Icon(Icons.offline_pin),
            title: Text(v.album.name),
            subtitle: Text(
              '${v.onPhone} of ${itemCount(v.total)}, ${formatBytes(v.bytes)}',
            ),
            onTap: () => openAlbum(context, page.keep, page.cache, albumOf(v)),
          ),
      ],
    );
  }
}

class _AlbumList extends StatelessWidget {
  const _AlbumList({
    required this.page,
    required this.search,
    required this.albums,
    required this.empty,
  });

  final AlbumsPage page;
  final TextEditingController search;
  final List<Album> albums;
  final String empty;

  @override
  Widget build(BuildContext context) {
    if (albums.isEmpty) return _list(context, albums, empty);
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: search,
            builder: (context, value, _) => TextField(
              key: const ValueKey<String>('album-search'),
              controller: search,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search by name',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: value.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close),
                        onPressed: search.clear,
                      ),
              ),
            ),
          ),
        ),
        Expanded(
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: search,
            builder: (context, value, _) {
              final wanted = value.text.trim().toLowerCase();
              final found = [
                for (final a in albums)
                  if (a.name.toLowerCase().contains(wanted)) a,
              ];
              return _list(context, found, 'No album name matches.');
            },
          ),
        ),
      ],
    );
  }

  Widget _list(BuildContext context, List<Album> albums, String empty) {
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
                  onTap: () => openAlbum(context, page.keep, page.cache, album),
                );
              },
            ),
    );
  }
}

/// Keep rules: what is kept by what it is, not by which album it is in.
class RulesList extends StatefulWidget {
  const RulesList({super.key, required this.keep, required this.cache});

  final KeepController keep;
  final ThumbnailCache cache;

  static const List<int> months = <int>[1, 3, 6, 12];

  @override
  State<RulesList> createState() => _RulesListState();
}

class _RulesListState extends State<RulesList>
    with AutomaticKeepAliveClientMixin {
  List<Person>? _people;
  String? _error;
  int _loads = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loads = widget.keep.loads;
    _load();
  }

  /// Refresh and pull to refresh ask for the albums, and the people are read again with them.
  @override
  void didUpdateWidget(RulesList old) {
    super.didUpdateWidget(old);
    if (widget.keep.loads == _loads) return;
    _loads = widget.keep.loads;
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final people = await widget.keep.people();
      if (mounted) setState(() => _people = people);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e.status == 403
            ? 'This key is missing person.read, so people cannot be listed.'
            : KeepController.albumMessage(e),
      );
    }
  }

  Widget _rule(String id, String name, IconData icon) {
    final view = widget.keep.viewOf(id);
    return ListTile(
      key: ValueKey<String>('rule-$name'),
      leading: Icon(icon),
      title: Text(name),
      subtitle: view == null
          ? null
          : Text(
              '${itemCount(view.total)}, ${formatBytes(view.bytes)} on this phone',
            ),
      trailing: view == null
          ? null
          : const Icon(Icons.offline_pin, semanticLabel: 'Kept'),
      onTap: () => openAlbum(
        context,
        widget.keep,
        widget.cache,
        Album(
          id: id,
          name: view?.album.name ?? name,
          count: view?.total ?? 0,
          owned: true,
          shared: false,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final people = _people;
    final error = _error;
    return ListView(
      children: <Widget>[
        _rule(favouritesRule, ruleName(favouritesRule), Icons.favorite_outline),
        for (final n in RulesList.months)
          _rule(monthsRule(n), ruleName(monthsRule(n)), Icons.date_range),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Semantics(
            header: true,
            child: Text(
              'People',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
        ),
        if (error != null)
          ListTile(
            title: Text(error),
            trailing: TextButton(
              onPressed: _load,
              child: const Text('Try again'),
            ),
          )
        else if (people == null)
          const Padding(
            padding: EdgeInsets.all(16),
            child: LinearProgressIndicator(),
          )
        else if (people.isEmpty)
          const ListTile(
            title: Text('Name people in Immich and they show up here.'),
          )
        else
          for (final p in people)
            _rule(personRule(p.id), p.name, Icons.person_outline),
      ],
    );
  }
}
