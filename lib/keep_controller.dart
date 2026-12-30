import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:stillferry_media/stillferry_media.dart';

import 'app_controller.dart';
import 'background/keep_run.dart';
import 'config.dart';
import 'core/albums.dart';
import 'core/keep_engine.dart';
import 'core/sizes.dart';
import 'core/upload_engine.dart';
import 'data/keep_store.dart';

/// One kept album as the screens show it.
class KeptView {
  const KeptView({
    required this.album,
    this.total = 0,
    this.onPhone = 0,
    this.waiting = 0,
    this.failed = 0,
    this.lost = 0,
    this.bytes = 0,
    this.frees = 0,
    this.capped = 0,
    this.inOtherFolder = 0,
    this.onlyCopy = 0,
    this.agedOut = false,
  });

  final KeptAlbum album;

  /// Every held item is older than the date rule covers, so age alone explains the question.
  final bool agedOut;
  final int total;
  final int onPhone;
  final int waiting;
  final int failed;

  /// Removed from the phone by somebody else.
  final int lost;

  /// What this album's files take on the phone.
  final int bytes;

  /// What stopping to keep it would free: files no other kept album needs.
  final int frees;

  /// Left out by the storage limit.
  final int capped;

  /// Saved once, in the folder of another kept album that asked for them too.
  final int inOtherFolder;

  /// Of the files stopping would remove, those the server is not known to still have.
  final int onlyCopy;
}

/// One thing in an album as the screens show it: with [mediaId] it is on the phone, and [state] says
/// why not when it is kept and is not.
class KeptItem {
  const KeptItem(this.asset, [this.mediaId, this.state]);

  final AlbumAsset asset;
  final int? mediaId;
  final KeptState? state;
}

/// What a kept album holds, matched to the files on the phone. [local] gives the media library ids of
/// photos the phone already had, by checksum.
List<KeptItem> keptItems(
  List<AlbumAsset> members,
  List<KeptFile> files,
  Map<String, int> local,
) {
  final rows = <String, KeptFile>{for (final f in files) f.checksum: f};
  return [
    for (final a in members)
      KeptItem(a, switch (rows[a.checksum]?.state) {
        KeptState.done || KeptState.changed => rows[a.checksum]!.mediaId,
        KeptState.elsewhere => local[a.checksum],
        _ => null,
      }, rows[a.checksum]?.state),
  ];
}

bool _agedOut(KeptAlbum album, List<AlbumAsset>? members, DateTime now) {
  final cutoff = ruleCutoffMs(album.id, now);
  if (cutoff == null || album.held.isEmpty) return false;
  final old = {
    for (final a in members ?? const <AlbumAsset>[])
      if (a.takenMs < cutoff) a.id,
  };
  return old.containsAll(album.held);
}

/// Works out what each kept album holds. Pure, so the numbers on screen are tested.
List<KeptView> keptViews(
  List<KeptAlbum> albums,
  Map<String, List<AlbumAsset>> members,
  List<KeptFile> files, {
  DateTime? now,
}) {
  final rows = <String, KeptFile>{for (final f in files) f.checksum: f};
  final users = <String, int>{};
  for (final album in albums) {
    for (final c in {
      for (final a in members[album.id] ?? const <AlbumAsset>[]) a.checksum,
    }) {
      users[c] = (users[c] ?? 0) + 1;
    }
  }
  return [
    for (final album in albums)
      () {
        var onPhone = 0, waiting = 0, failed = 0, lost = 0;
        var bytes = 0, frees = 0, capped = 0, other = 0, only = 0;
        // Items the server stopped listing, or the whole album when it is gone for this account.
        final unsure = {
          for (final a in members[album.id] ?? const <AlbumAsset>[])
            if (album.problem == AlbumProblem.gone || album.held.contains(a.id))
              a.checksum,
        };
        final wanted = {
          for (final a in members[album.id] ?? const <AlbumAsset>[]) a.checksum,
        };
        for (final c in wanted) {
          final f = rows[c];
          switch (f?.state) {
            case KeptState.done:
              onPhone++;
              bytes += f!.size;
              if (users[c] == 1) {
                frees += f.size;
                if (unsure.contains(c)) only++;
              }
              if (f.folder != album.folder) other++;
            case KeptState.capped:
              capped++;
            case KeptState.elsewhere:
            case KeptState.changed:
              onPhone++;
            case KeptState.failed:
              failed++;
            case KeptState.lost:
              lost++;
            case KeptState.waiting:
            case KeptState.retry:
            case null:
              waiting++;
          }
        }
        return KeptView(
          agedOut: _agedOut(album, members[album.id], now ?? DateTime.now()),
          album: album,
          total: wanted.length,
          onPhone: onPhone,
          waiting: waiting,
          failed: failed,
          lost: lost,
          bytes: bytes,
          frees: frees,
          capped: capped,
          inOtherFolder: other,
          onlyCopy: only,
        );
      }(),
  ];
}

/// What one album holds and what keeping it would take.
class AlbumDetail {
  const AlbumDetail({
    required this.assets,
    required this.size,
    required this.add,
    required this.need,
    required this.free,
    this.waiting = 0,
  });

  final List<AlbumAsset> assets;
  final int size;
  final int add;
  final int need;
  final int free;

  /// Bytes other kept albums are still waiting for, counted in [need].
  final int waiting;

  bool get fits => need <= free;
}

/// The albums on the server and the ones kept on the phone. Downloading is done by the long run and
/// the periodic job; this only changes what is asked for and shows where it stands.
class KeepController extends ChangeNotifier {
  KeepController(this.app) : store = SqliteKeepStore(app.db) {
    _config = app.server;
    app.addListener(_serverMayHaveChanged);
  }

  final AppController app;
  final SqliteKeepStore store;

  MediaStoreClient get media => app.media;

  /// Null until the server has answered once.
  List<Album>? albums;
  String? albumsError;
  bool loadingAlbums = false;

  /// How often the server has been asked for its albums, so the people are read again with them.
  int loads = 0;

  List<KeptView> kept = const <KeptView>[];
  int bytes = 0;
  BacklogState running = BacklogState.idle;
  bool paused = false;
  bool stopped = false;
  bool chargingOnly = false;
  bool charging = true;
  bool keyRefused = false;

  /// "Wi-Fi only" is on and the network in use is metered.
  bool offWifi = false;

  /// The server waits for the person's home network.
  bool away = false;

  /// The storage limit in bytes, or null for none.
  int? cap;

  /// Waiting files too large for the free space on the phone.
  int noRoom = 0;

  /// The server's albums are offered in the system file picker.
  bool attach = true;

  Timer? _poll;
  bool _reloading = false;
  bool _disposed = false;

  /// The server and key the list of albums came from.
  ServerConfig? _config;
  bool _stale = false;

  /// Android 10 puts kept videos under Movies, so the folders named on screen include it.
  bool videosUnderMovies = false;

  void _serverMayHaveChanged() {
    final server = app.server;
    if (identical(server, _config) || server == null) return;
    _config = server;
    albums = null;
    albumsError = null;
    if (loadingAlbums) {
      _stale = true;
    } else {
      unawaited(loadAlbums());
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<KeepEngine> _engine() =>
      keepEngineFor(app.db, media, app.api!, app.settings);

  Future<void> start() async {
    _poll ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(reload()),
    );
    videosUnderMovies = await media.videosUnderMovies();
    await reload();
    await loadAlbums();
  }

  /// Back on screen: look at what is still on the phone and ask the server again.
  Future<void> resume() async {
    if (app.server == null) return;
    if (kept.isNotEmpty) await _bringUpToDate();
    await loadAlbums();
  }

  /// Looks at the phone and asks the server here, without a notification; the long run is started only
  /// when that leaves something to download.
  /// Says why the server could not be asked, or that another run is at it.
  Future<String?> _bringUpToDate() async {
    final api = app.api;
    if (api == null) return null;
    String? problem;
    try {
      final report = await runKeep(
        app.db,
        media,
        app.settings,
        api,
        owner: 'app',
        deadlineMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (report == null && (await store.albums()).isNotEmpty) {
        problem = 'A download is running. Try again when it has finished.';
      }
    } on ApiException catch (e) {
      albumsError = albumMessage(e);
      problem = '$albumsError.';
    }
    await _carryOn();
    return problem;
  }

  Future<void> loadAlbums() async {
    final api = app.api;
    if (api == null || loadingAlbums) return;
    loadingAlbums = true;
    loads++;
    albumsError = null;
    _notify();
    try {
      final found = await api.albums();
      if (!_stale) albums = found;
    } on ApiException catch (e) {
      if (!_stale) albumsError = albumMessage(e);
    } finally {
      loadingAlbums = false;
      _notify();
    }
    if (_stale) {
      _stale = false;
      await loadAlbums();
    }
  }

  static String albumMessage(ApiException e) => switch (e.kind) {
    ApiFailure.auth =>
      e.status == 403
          ? 'This key is missing album.read or asset.download'
          : 'The server refused your key',
    ApiFailure.network || ApiFailure.timeout => 'Your server is not reachable',
    ApiFailure.certificate => 'The certificate is not the one you accepted',
    ApiFailure.rejected =>
      'This album was deleted or is no longer shared with you',
    ApiFailure.server => 'The server had a problem, try again',
    ApiFailure.notImmich => 'No Immich server at that address',
    ApiFailure.awayFromHome => 'Waiting for your home network',
  };

  Future<void> reload() async {
    if (_reloading) return;
    _reloading = true;
    try {
      // The rows are read again only when one of them changed.
      final revision = await app.db.revision('kept');
      if (revision != _revision) {
        final rows = await store.albums();
        final members = <String, List<AlbumAsset>>{
          for (final a in rows) a.id: await store.members(a.id),
        };
        final files = await store.files();
        _views = keptViews(rows, members, files);
        _total = files
            .where((f) => f.state == KeptState.done)
            .fold<int>(0, (sum, f) => sum + f.size);
        _dueSizes = [
          for (final f in files)
            if (f.state == KeptState.waiting || f.state == KeptState.retry)
              f.size,
        ];
        _revision = revision;
      }
      final state = await media.backlogState();
      final pausedNow = await app.settings.flag(SettingKeys.keepPaused);
      final stoppedNow = await media.stopPressed();
      final chargingNow = await app.settings.flag(SettingKeys.chargingOnly);
      final plugged = !chargingNow || await media.isCharging();
      final refused = await app.settings.flag(SettingKeys.authFailed);
      final metered =
          await app.settings.flag(SettingKeys.wifiOnly, fallback: true) &&
          await media.isMetered();
      await app.lookAtNetwork();
      final awayNow = app.awayFromHome;
      final capNow = await app.settings.storageCap();
      final attachNow = !await app.settings.flag(SettingKeys.attachOff);
      var tooLarge = 0;
      if (_dueSizes.isNotEmpty) {
        final free = await media.freeBytes();
        tooLarge = _dueSizes
            .where((size) => size * 2 + KeepEngine.defaultSpare > free)
            .length;
      }
      final signature = [
        revision,
        state,
        pausedNow,
        stoppedNow,
        chargingNow,
        plugged,
        refused,
        metered,
        awayNow,
        capNow,
        attachNow,
        tooLarge,
      ].join('|');
      if (signature == _signature) return;
      _signature = signature;
      kept = _views;
      bytes = _total;
      running = state;
      paused = pausedNow;
      stopped = stoppedNow;
      chargingOnly = chargingNow;
      charging = plugged;
      keyRefused = refused;
      offWifi = metered;
      final cameHome = away && !awayNow;
      away = awayNow;
      if (cameHome) unawaited(loadAlbums());
      cap = capNow;
      attach = attachNow;
      noRoom = tooLarge;
      _notify();
    } finally {
      _reloading = false;
    }
  }

  String _signature = '';
  int _revision = -1;
  List<KeptView> _views = const <KeptView>[];
  int _total = 0;
  List<int> _dueSizes = const <int>[];

  KeptView? viewOf(String albumId) =>
      kept.where((v) => v.album.id == albumId).firstOrNull;

  /// The files of [album] and whether they fit. Throws [ApiException].
  Future<AlbumDetail> detail(Album album) async {
    final assets = await app.api!.albumAssets(album.id);
    final cost = await (await _engine()).cost(assets);
    return AlbumDetail(
      assets: assets,
      size: assets.fold<int>(0, (sum, a) => sum + a.size),
      add: cost.add,
      need: cost.need,
      free: cost.free,
      waiting: cost.waiting,
    );
  }

  /// The files of a kept album or rule, from what the phone knows. Needs no server.
  Future<List<KeptItem>> items(String albumId) async {
    final members = await store.members(albumId);
    final files = await store.files();
    final local = files.any((f) => f.state == KeptState.elsewhere)
        ? <String, int>{
            for (final a in await app.db.localAssets())
              if (a.checksum != null) a.checksum!: a.id,
          }
        : const <String, int>{};
    return keptItems(members, files, local);
  }

  /// The people a rule can follow. Throws [ApiException].
  Future<List<Person>> people() => app.api!.people();

  /// What a storage limit of [limit] bytes would take off the phone.
  Future<({int files, int bytes})> capPreview(int limit) async =>
      (await _engine()).capPreview(limit);

  Future<({bool unchecked, int stays})> capCaveats(int limit) async =>
      (await _engine()).capCaveats(limit);

  Future<void> setCap(int? bytes) async {
    await app.settings.setStorageCap(bytes);
    await (await _engine()).settle();
    await reload();
    await _carryOn();
  }

  Future<void> setAttach(bool value) async {
    await app.settings.setFlag(SettingKeys.attachOff, !value);
    await media.rootsChanged();
    await reload();
  }

  Future<void> _carryOn() async {
    await app.continueDownloads();
    await app.schedule();
    await reload();
  }

  /// Returns why the album cannot be kept, or null once it is.
  Future<String?> keep(Album album, AlbumDetail detail) async {
    final engine = await _engine();
    final cost = await engine.cost(detail.assets);
    if (cost.need > cost.free) {
      return 'Not enough space: this needs ${formatBytes(cost.need)}, '
          '${formatBytes(cost.free)} is free';
    }
    await engine.keep(album, detail.assets);
    await media.clearStopPressed();
    await media.requestNotifications();
    await _carryOn();
    return null;
  }

  Future<Released> remove(String albumId) async {
    final released = await (await _engine()).remove(albumId);
    await app.schedule();
    await reload();
    // Under a storage limit the room freed here goes to files that were left out.
    if (kept.any((v) => v.waiting > 0)) await _carryOn();
    return released;
  }

  /// [shown] are the items the question was about.
  Future<void> approveRemoval(String albumId, [Set<String>? shown]) async {
    final held = shown ?? viewOf(albumId)?.album.held;
    if (held == null) return;
    await (await _engine()).approveRemoval(albumId, held);
    await reload();
  }

  Future<void> keepRemoved(String albumId) async {
    final held = viewOf(albumId)?.album.held;
    if (held == null) return;
    await (await _engine()).keepRemoved(albumId, held);
    await reload();
  }

  /// Asks for the files again. A pause or a Stop still holds.
  Future<void> downloadAgain(String albumId) async {
    await (await _engine()).fetchAgain(albumId);
    await reload();
    await _carryOn();
  }

  /// "Check now" and "Try again": asks the server, and lifts neither a pause nor a Stop. Returns
  /// what came of it, to be said on screen.
  Future<String> checkNow() async {
    await app.settings.setFlag(SettingKeys.authFailed, false);
    app.authFailed = false;
    final problem = await _bringUpToDate();
    if (problem != null) return problem;
    if (await app.settings.flag(SettingKeys.authFailed)) {
      return 'The server refused your key.';
    }
    final albums = await store.albums();
    if (albums.any((a) => a.problem == AlbumProblem.unreachable)) {
      return 'Your server is not reachable.';
    }
    return albums.isEmpty
        ? 'Nothing is kept yet.'
        : 'Checked with your server.';
  }

  /// "Resume" and "Download now".
  Future<void> resumeDownloads() async {
    await app.settings.setFlag(SettingKeys.keepPaused, false);
    await app.settings.setFlag(SettingKeys.authFailed, false);
    app.authFailed = false;
    await media.clearStopPressed();
    await _bringUpToDate();
  }

  Future<void> setPaused(bool value) async {
    await app.settings.setFlag(SettingKeys.keepPaused, value);
    if (value) {
      await reload();
    } else {
      await resumeDownloads();
    }
  }

  Future<void> setChargingOnly(bool value) async {
    await app.settings.setFlag(SettingKeys.chargingOnly, value);
    await reload();
    await _carryOn();
  }

  /// Signed out: nothing kept any more, the files stay.
  void forget() {
    albums = null;
    albumsError = null;
    kept = const <KeptView>[];
    bytes = 0;
    _signature = '';
    _config = null;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    app.removeListener(_serverMayHaveChanged);
    _poll?.cancel();
    super.dispose();
  }
}
