/// Keeping chosen albums on the phone as ordinary files.
///
/// One file per content (SHA-1), however many kept albums hold it. A download is checked against the
/// server's checksum before and after it enters the media library. A file is deleted only when this app
/// wrote it, no kept album needs it any more and its bytes still are what was written.
library;

import 'dart:async';

import 'albums.dart';
import 'upload_engine.dart';

/// Lifecycle of one file the kept albums ask for.
///
///     waiting -> done            (downloaded, verified, in the media library)
///        |  \-> retry -> done
///        |  \-> failed           (gave up)
///     elsewhere                  (the phone already has these bytes outside Stillferry)
///     done -> lost               (somebody removed it from the phone: not fetched again unasked)
///     done -> changed            (somebody edited it: left alone)
///     capped                     (the storage limit leaves it out: newest files come first)
enum KeptState {
  waiting,
  retry,
  done,
  failed,
  elsewhere,
  lost,
  changed,
  capped,
}

enum AlbumProblem { none, gone, unreachable, incomplete }

class KeptAlbum {
  const KeptAlbum({
    required this.id,
    required this.name,
    required this.folder,
    this.owned = true,
    this.shared = false,
    this.addedMs = 0,
    this.checkedMs = 0,
    this.problem = AlbumProblem.none,
    this.held = const <String>{},
  });

  final String id;
  final String name;

  /// Directory under `Pictures/Stillferry/`. Fixed when the album is first kept.
  final String folder;
  final bool owned;
  final bool shared;
  final int addedMs;

  /// When the server last answered for this album.
  final int checkedMs;
  final AlbumProblem problem;

  /// Asset ids the server no longer lists, waiting for a yes before their files go.
  final Set<String> held;

  KeptAlbum copyWith({
    String? name,
    bool? shared,
    int? checkedMs,
    AlbumProblem? problem,
    Set<String>? held,
  }) => KeptAlbum(
    id: id,
    name: name ?? this.name,
    folder: folder,
    owned: owned,
    shared: shared ?? this.shared,
    addedMs: addedMs,
    checkedMs: checkedMs ?? this.checkedMs,
    problem: problem ?? this.problem,
    held: held ?? this.held,
  );
}

class KeptFile {
  const KeptFile({
    required this.checksum,
    required this.assetId,
    required this.name,
    required this.mime,
    required this.takenMs,
    required this.size,
    required this.folder,
    this.state = KeptState.waiting,
    this.mediaId,
    this.modifiedMs = 0,
    this.attempts = 0,
    this.nextAttemptMs = 0,
    this.error,
  });

  final String checksum;
  final String assetId;
  final String name;
  final String mime;
  final int takenMs;
  final int size;
  final String folder;
  final KeptState state;

  /// The media library's id of the file this app wrote.
  final int? mediaId;
  final int modifiedMs;
  final int attempts;
  final int nextAttemptMs;
  final String? error;

  KeptFile copyWith({
    String? assetId,
    String? folder,
    KeptState? state,
    int? mediaId,
    bool clearMedia = false,
    int? modifiedMs,
    int? attempts,
    int? nextAttemptMs,
    String? error,
    bool clearError = false,
  }) => KeptFile(
    checksum: checksum,
    assetId: assetId ?? this.assetId,
    name: name,
    mime: mime,
    takenMs: takenMs,
    size: size,
    folder: folder ?? this.folder,
    state: state ?? this.state,
    mediaId: clearMedia ? null : (mediaId ?? this.mediaId),
    modifiedMs: modifiedMs ?? this.modifiedMs,
    attempts: attempts ?? this.attempts,
    nextAttemptMs: nextAttemptMs ?? this.nextAttemptMs,
    error: clearError ? null : (error ?? this.error),
  );
}

abstract class KeepStore {
  Future<List<KeptAlbum>> albums();
  Future<void> putAlbum(KeptAlbum album);

  /// Removes the album and what it asked for. Files are settled by the engine afterwards.
  Future<void> deleteAlbum(String id);
  Future<List<AlbumAsset>> members(String albumId);
  Future<void> setMembers(String albumId, List<AlbumAsset> assets);
  Future<List<KeptFile>> files();
  Future<void> putFile(KeptFile file);

  /// Writes [file] only while its row is still there, in one step, and says whether it was. An album
  /// removed during a download must not come back with its file.
  Future<bool> updateFile(KeptFile file);
  Future<void> deleteFile(String checksum);

  /// The row of one content, or null.
  Future<KeptFile?> file(String checksum);

  /// The newest file a download run would take next, leaving out [skip], and how many there are.
  Future<({KeptFile? next, int count})> due(int nowMs, Set<String> skip);

  /// The files of the media library that a row already names.
  Future<Set<int>> mediaIds();

  /// The file is the person's from now on: backup counts it like any other photo of theirs.
  Future<void> markOwn(int mediaId);
}

/// What the server says about one album.
class AlbumListing {
  const AlbumListing({
    required this.name,
    required this.shared,
    required this.count,
    required this.assets,
  });

  final String name;
  final bool shared;

  /// The server's own count of the album. A list shorter than this is not the whole album.
  final int count;
  final List<AlbumAsset> assets;
}

abstract class KeepRemote {
  /// Throws [ApiException]; [ApiFailure.rejected] when the album is gone or no longer shared.
  Future<AlbumListing> listing(String albumId);

  /// Downloads (or finishes downloading) the original into a private file and returns its path.
  Future<String> fetch(
    KeptFile file, {
    void Function(int received)? onBytes,
    bool Function()? stopped,
  });

  /// Drops the private file of [checksum], whole or partial.
  Future<void> discard(String checksum);
}

class DeviceFile {
  const DeviceFile({
    required this.id,
    required this.folder,
    required this.size,
    required this.modifiedMs,
    required this.path,
    this.trashed = false,
  });

  final int id;
  final String folder;
  final int size;
  final int modifiedMs;
  final String path;
  final bool trashed;
}

/// The phone's side: only ever files under `Pictures/Stillferry/`.
abstract class KeepDevice {
  Future<DeviceFile?> stat(int mediaId);

  /// The files this app wrote, in one folder or all of them.
  Future<List<DeviceFile>> list([String? folder]);
  Future<String> sha1(String path);
  Future<DeviceFile> publish(String source, KeptFile file);
  Future<bool> delete(int mediaId);

  /// Null when the file could not be moved.
  Future<DeviceFile?> move(int mediaId, String folder);
  Future<int> freeBytes();

  /// Checksums of photos the phone already has that this app did not write. Empty without the right
  /// to see them.
  Future<Set<String>> otherChecksums();
}

/// Why a download run left work behind: held by the gate, a refused key, files too large for the free
/// space, or a server that does not answer.
enum KeepBlock { none, gate, auth, space, server }

/// The server was not there to answer, which says nothing about the file asked for.
bool serverAway(ApiException e) =>
    e.kind == ApiFailure.network ||
    e.kind == ApiFailure.timeout ||
    e.kind == ApiFailure.certificate ||
    e.kind == ApiFailure.notImmich ||
    e.kind == ApiFailure.awayFromHome ||
    e.status == 502 ||
    e.status == 503 ||
    e.status == 504;

class KeepReport {
  int downloaded = 0;
  int failed = 0;
  KeepBlock block = KeepBlock.none;
  bool moreWork = false;
  int? nextDueMs;
}

/// What releasing files did.
class Released {
  int deleted = 0;
  int bytes = 0;

  /// Files left in place because they changed, or Android would not let them go.
  int left = 0;
}

/// The name of an album's directory: what a gallery shows, so as close to the album's name as the
/// file system allows, and unlike any other kept album's.
String folderFor(String name, Iterable<String> taken) {
  var base = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^\.+|\.+$'), '')
      .trim();
  if (base.length > 60) base = base.substring(0, 60).trim();
  if (base.isEmpty) base = 'Album';
  final used = <String>{for (final t in taken) t.toLowerCase()};
  var candidate = base;
  for (var n = 2; used.contains(candidate.toLowerCase()); n++) {
    candidate = '$base $n';
  }
  return candidate;
}

/// A removal this large asks first: more than [maxSilent] files, or more than half the album.
bool removalAsks(int removed, int had, {int maxSilent = 20}) =>
    removed > 0 && (removed > maxSilent || removed * 2 > had);

class KeepEngine {
  KeepEngine({
    required this.store,
    required this.remote,
    required this.device,
    required this.nowMs,
    this.gate = const AlwaysAllowed(),
    this.policy = const RetryPolicy(),
    this.spareBytes = defaultSpare,
    this.onProgress,
    this.cap,
    this.watch = const Duration(seconds: 2),
  });

  final KeepStore store;
  final KeepRemote remote;
  final KeepDevice device;
  final int Function() nowMs;
  final RunGate gate;
  final RetryPolicy policy;

  /// Room that stays free on the phone.
  final int spareBytes;
  static const int defaultSpare = 200 * 1024 * 1024;

  /// The most the kept files may take, or null for no limit.
  final Future<int?> Function()? cap;

  /// How often the gate is asked while one file is coming in, so a pause or a lost Wi-Fi stops a
  /// large video in the middle.
  final Duration watch;

  /// The file being fetched, how many are left after the finished ones, and the bytes of this one.
  final void Function(KeptFile file, int done, int total, int received)?
  onProgress;

  /// Bytes that keeping [assets] would add to the phone, and the room needed while doing it (a file
  /// is downloaded first and then copied into the library, so the largest is there twice). Files other
  /// albums still wait for need their room too: they are [waiting].
  Future<({int add, int need, int free, int waiting})> cost(
    List<AlbumAsset> assets,
  ) async {
    final rows = await store.files();
    final have = <String>{
      for (final f in rows)
        if (f.state == KeptState.done || f.state == KeptState.elsewhere)
          f.checksum,
      ...await device.otherChecksums(),
    };
    have.addAll(await _alreadyWritten(assets, rows, have));
    var add = 0;
    var largest = 0;
    final seen = <String>{};
    for (final a in assets) {
      if (have.contains(a.checksum) || !seen.add(a.checksum)) continue;
      add += a.size;
      if (a.size > largest) largest = a.size;
    }
    var waiting = 0;
    for (final f in rows) {
      if (f.state != KeptState.waiting && f.state != KeptState.retry) continue;
      if (seen.contains(f.checksum)) continue;
      waiting += f.size;
      if (f.size > largest) largest = f.size;
    }
    // Under a storage limit no more than the limit ever comes in.
    final limit = await cap?.call();
    final all = add + waiting;
    final most = limit == null || all < limit ? all : limit;
    return (
      waiting: waiting,
      add: add,
      need: add == 0
          ? 0
          : most + (largest < most ? largest : most) + spareBytes,
      free: await device.freeBytes(),
    );
  }

  /// Of [assets], the contents this app already wrote and no row knows about, as after a sign out: the
  /// download takes those files back instead of fetching them.
  Future<Set<String>> _alreadyWritten(
    List<AlbumAsset> assets,
    List<KeptFile> rows,
    Set<String> have,
  ) async {
    final missing = [
      for (final a in assets)
        if (!have.contains(a.checksum)) a,
    ];
    if (missing.isEmpty) return const <String>{};
    final sizes = {for (final a in missing) a.size};
    final known = {for (final f in rows) f.mediaId};
    final found = <String>{};
    for (final file in await device.list()) {
      if (file.trashed || known.contains(file.id)) continue;
      if (sizes.contains(file.size)) found.add(await device.sha1(file.path));
    }
    return found;
  }

  /// What the server may no longer have: every album asking for it is gone, or holds it for an answer.
  Future<Set<String>> _unsure() async {
    final unsure = <String>{};
    final safe = <String>{};
    for (final album in await store.albums()) {
      for (final a in await store.members(album.id)) {
        final doubt =
            album.problem == AlbumProblem.gone || album.held.contains(a.id);
        (doubt ? unsure : safe).add(a.checksum);
      }
    }
    return unsure.difference(safe);
  }

  /// What the question about a limit has to say besides the count: whether the server could be asked
  /// about what goes, and how many files stay over the limit because it may not have them.
  Future<({bool unchecked, int stays})> capCaveats(int limit) async {
    final rows = {for (final f in await store.files()) f.checksum: f};
    final wanted = await _wanted();
    final others = await device.otherChecksums();
    final unsure = await _unsure();
    final over = _overLimit(wanted, rows, others, limit, unsure);
    final blind = _overLimit(wanted, rows, others, limit, const <String>{});
    final checked = <String>{};
    for (final album in await store.albums()) {
      if (album.problem != AlbumProblem.none) continue;
      for (final a in await store.members(album.id)) {
        checked.add(a.checksum);
      }
    }
    return (
      unchecked: over.any(
        (c) => rows[c]?.state == KeptState.done && !checked.contains(c),
      ),
      stays: unsure
          .where((c) => rows[c]?.state == KeptState.done && blind.contains(c))
          .length,
    );
  }

  /// What a storage limit of [limit] bytes would take off the phone now.
  Future<({int files, int bytes})> capPreview(int limit) async {
    final rows = await store.files();
    final over = _overLimit(
      await _wanted(),
      {for (final f in rows) f.checksum: f},
      await device.otherChecksums(),
      limit,
      await _unsure(),
    );
    var files = 0;
    var bytes = 0;
    for (final f in rows) {
      if (f.state != KeptState.done || !over.contains(f.checksum)) continue;
      files++;
      bytes += f.size;
    }
    return (files: files, bytes: bytes);
  }

  /// What the kept albums and rules ask for, each content once.
  Future<Map<String, AlbumAsset>> _wanted() async {
    final wanted = <String, AlbumAsset>{};
    for (final album in await store.albums()) {
      for (final a in await store.members(album.id)) {
        wanted.putIfAbsent(a.checksum, () => a);
      }
    }
    return wanted;
  }

  /// The contents a limit leaves out: files are counted newest first, and each that no longer fits
  /// is left out. Only files this app would write count, so a photo the phone already has, an edited
  /// one and one given up on take no room.
  static Set<String> _overLimit(
    Map<String, AlbumAsset> wanted,
    Map<String, KeptFile> rows,
    Set<String> others,
    int? limit,
    Set<String> unsure,
  ) {
    if (limit == null) return const <String>{};
    final newestFirst = wanted.values.toList()
      ..sort((a, b) {
        final byTime = b.takenMs.compareTo(a.takenMs);
        return byTime != 0 ? byTime : a.checksum.compareTo(b.checksum);
      });
    // What may be the only copy is never taken. It is on the phone, so it takes its room first.
    bool stays(String c) =>
        unsure.contains(c) && rows[c]?.state == KeptState.done;
    var used = newestFirst
        .where((a) => stays(a.checksum))
        .fold<int>(0, (sum, a) => sum + a.size);
    final over = <String>{};
    for (final a in newestFirst) {
      if (stays(a.checksum)) continue;
      final state = rows[a.checksum]?.state;
      if (state == KeptState.changed ||
          state == KeptState.lost ||
          state == KeptState.failed ||
          (others.contains(a.checksum) && state != KeptState.done)) {
        continue;
      }
      if (used + a.size > limit) {
        over.add(a.checksum);
      } else {
        used += a.size;
      }
    }
    return over;
  }

  Future<KeptAlbum> keep(Album album, List<AlbumAsset> assets) async {
    final kept = await store.albums();
    final old = kept.where((a) => a.id == album.id).firstOrNull;
    final row = KeptAlbum(
      id: album.id,
      name: album.name,
      folder:
          old?.folder ??
          folderFor(album.name, [for (final a in kept) a.folder]),
      owned: album.owned,
      shared: album.shared,
      addedMs: old?.addedMs ?? nowMs(),
      checkedMs: nowMs(),
    );
    await store.setMembers(album.id, assets);
    await store.putAlbum(row);
    await settle();
    return row;
  }

  /// Stops keeping an album and frees what only it needed.
  Future<Released> remove(String albumId) async {
    await store.deleteAlbum(albumId);
    return settle();
  }

  /// Brings the file rows in line with what the kept albums ask for: adds what is new, moves what
  /// lives in a folder of an album that no longer wants it, releases what nobody wants and what the
  /// storage limit leaves out.
  Future<Released> settle() async {
    // A file two of them ask for lives in an album's folder before a rule's, so a rule never leaves
    // a real album's folder short.
    final albums = await store.albums()
      ..sort((a, b) {
        final byKind = (isRule(a.id) ? 1 : 0) - (isRule(b.id) ? 1 : 0);
        return byKind != 0 ? byKind : a.addedMs.compareTo(b.addedMs);
      });
    final wanted = <String, AlbumAsset>{};
    final folders = <String, List<String>>{};
    for (final album in albums) {
      for (final a in await store.members(album.id)) {
        wanted.putIfAbsent(a.checksum, () => a);
        (folders[a.checksum] ??= <String>[]).add(album.folder);
      }
    }
    final rows = <String, KeptFile>{
      for (final f in await store.files()) f.checksum: f,
    };
    final released = Released();
    final ruleFolders = <String>{
      for (final album in albums)
        if (isRule(album.id)) album.folder,
    };
    for (final row in rows.values) {
      if (!wanted.containsKey(row.checksum)) await _release(row, released);
    }
    final others = await device.otherChecksums();
    final over = _overLimit(
      wanted,
      rows,
      others,
      await cap?.call(),
      await _unsure(),
    );
    // Room is made before anything new is asked for.
    for (final c in over) {
      final row = rows[c];
      if (row == null) continue;
      if (row.state == KeptState.done) {
        final state = await _evict(row, released);
        rows[c] = row.copyWith(
          state: state,
          clearMedia: state == KeptState.capped,
        );
        await store.updateFile(rows[c]!);
      } else if (row.state == KeptState.waiting ||
          row.state == KeptState.retry) {
        await remote.discard(c);
        rows[c] = row.copyWith(state: KeptState.capped, clearError: true);
        await store.updateFile(rows[c]!);
      }
    }
    for (final entry in wanted.entries) {
      final homes = folders[entry.key]!;
      final a = entry.value;
      final row = rows[entry.key];
      if (row == null) {
        await store.putFile(
          KeptFile(
            checksum: a.checksum,
            assetId: a.id,
            name: a.name,
            mime: a.mime,
            takenMs: a.takenMs,
            size: a.size,
            folder: homes.first,
            state: others.contains(a.checksum)
                ? KeptState.elsewhere
                : over.contains(a.checksum)
                ? KeptState.capped
                : KeptState.waiting,
          ),
        );
        continue;
      }
      var next = row;
      // The same bytes may now be known under another asset: the download asks for that one.
      if (next.assetId != a.id) next = next.copyWith(assetId: a.id);
      final onPhone = others.contains(entry.key);
      if (next.state == KeptState.elsewhere && !onPhone) {
        next = next.copyWith(
          state: over.contains(entry.key)
              ? KeptState.capped
              : KeptState.waiting,
        );
      } else if ((next.state == KeptState.waiting ||
              next.state == KeptState.capped) &&
          onPhone) {
        next = next.copyWith(state: KeptState.elsewhere);
      } else if (next.state == KeptState.capped && !over.contains(entry.key)) {
        next = next.copyWith(state: KeptState.waiting, attempts: 0);
      }
      final inRuleFolder =
          ruleFolders.contains(next.folder) &&
          !ruleFolders.contains(homes.first);
      if (!homes.contains(next.folder) || inRuleFolder) {
        final id = next.mediaId;
        if (next.state == KeptState.done && id != null) {
          final file = await device.stat(id);
          // A file somebody edited is theirs: it is not moved either.
          if (file != null &&
              !file.trashed &&
              await device.sha1(file.path) == next.checksum) {
            final moved = await device.move(id, homes.first);
            if (moved != null) next = next.copyWith(folder: moved.folder);
          }
        } else {
          next = next.copyWith(folder: homes.first);
        }
      }
      if (!identical(next, row)) await store.updateFile(next);
    }
    return released;
  }

  /// Takes a file off the phone because the storage limit leaves it out. Returns what its row is now:
  /// only an unchanged file of this app's is deleted.
  Future<KeptState> _evict(KeptFile row, Released out) async {
    final id = row.mediaId;
    if (id == null) return KeptState.capped;
    final file = await device.stat(id);
    if (file == null || file.trashed) return KeptState.lost;
    if (await device.sha1(file.path) != row.checksum) {
      await store.markOwn(id);
      return KeptState.changed;
    }
    if (!await device.delete(id)) return KeptState.done;
    out.deleted++;
    out.bytes += file.size;
    return KeptState.capped;
  }

  Future<void> _release(KeptFile row, Released out) async {
    final id = row.mediaId;
    if (row.state == KeptState.done && id != null) {
      final file = await device.stat(id);
      if (file != null && !file.trashed) {
        // Only the bytes this app wrote are its to delete.
        if (await device.sha1(file.path) == row.checksum &&
            await device.delete(id)) {
          out.deleted++;
          out.bytes += file.size;
        } else {
          out.left++;
          await store.markOwn(id);
        }
      }
    }
    await remote.discard(row.checksum);
    await store.deleteFile(row.checksum);
  }

  /// Notices files somebody else removed or edited, and ones restored from the phone's trash.
  Future<void> check() async {
    final rows = [
      for (final f in await store.files())
        if (f.mediaId != null &&
            (f.state == KeptState.done || f.state == KeptState.lost))
          f,
    ];
    if (rows.isEmpty) return;
    final listed = <int, DeviceFile>{
      for (final f in await device.list()) f.id: f,
    };
    for (final row in rows) {
      // Asked one by one only for what the list does not show: moved out of the folder, in the
      // trash, or gone.
      final file = listed[row.mediaId] ?? await device.stat(row.mediaId!);
      if (file == null || file.trashed) {
        if (row.state == KeptState.done) {
          await store.updateFile(row.copyWith(state: KeptState.lost));
        }
        continue;
      }
      if (row.state == KeptState.done &&
          file.size == row.size &&
          file.modifiedMs == row.modifiedMs) {
        continue;
      }
      final same = await device.sha1(file.path) == row.checksum;
      if (!same) await store.markOwn(file.id);
      await store.updateFile(
        row.copyWith(
          state: same ? KeptState.done : KeptState.changed,
          modifiedMs: file.modifiedMs,
        ),
      );
    }
  }

  /// "Download again" on one kept album: its files that were removed from the phone, and the ones
  /// given up on.
  Future<int> fetchAgain(String albumId) async {
    final theirs = {for (final a in await store.members(albumId)) a.checksum};
    var n = 0;
    for (final row in await store.files()) {
      final over = row.state == KeptState.lost || row.state == KeptState.failed;
      if (!over || !theirs.contains(row.checksum)) continue;
      await store.putFile(
        row.copyWith(
          state: KeptState.waiting,
          attempts: 0,
          clearMedia: true,
          clearError: true,
        ),
      );
      n++;
    }
    // What is asked for again still has to fit the storage limit.
    if (n > 0 && await cap?.call() != null) await settle();
    return n;
  }

  /// Asks the server what each kept album holds now. Anything short of a whole answer removes
  /// nothing. Throws only for a refused key.
  Future<void> sync() async {
    for (final album in await store.albums()) {
      await syncAlbum(album);
    }
    await settle();
  }

  Future<KeptAlbum?> _album(String id) async =>
      (await store.albums()).where((a) => a.id == id).firstOrNull;

  Future<void> syncAlbum(KeptAlbum asked) async {
    AlbumListing? answer;
    ApiException? refused;
    try {
      answer = await remote.listing(asked.id);
    } on ApiException catch (e) {
      if (e.kind == ApiFailure.auth) rethrow;
      refused = e;
    }
    // Asking takes a while: an album removed meanwhile must not come back.
    final album = await _album(asked.id);
    if (album == null) return;
    final listing = answer;
    if (listing == null) {
      final e = refused!;
      await store.putAlbum(
        album.copyWith(
          problem: e.kind == ApiFailure.rejected
              ? AlbumProblem.gone
              : AlbumProblem.unreachable,
        ),
      );
      return;
    }
    final had = await store.members(album.id);
    final now = <String, AlbumAsset>{for (final a in listing.assets) a.id: a};
    final whole = listing.assets.length >= listing.count;
    final gone = <AlbumAsset>[
      for (final a in had)
        if (!now.containsKey(a.id)) a,
    ];
    // Only an answer ends a question. More photos arriving, or some coming back, must not turn a
    // held removal into a small one that goes without asking.
    final unanswered = album.held.difference(now.keys.toSet());
    var held = <String>{};
    final keepToo = <AlbumAsset>[];
    if (!whole) {
      keepToo.addAll(gone);
      held = unanswered;
    } else if (unanswered.isNotEmpty || removalAsks(gone.length, had.length)) {
      keepToo.addAll(gone);
      held = {for (final a in gone) a.id};
    }
    await store.setMembers(album.id, [...now.values, ...keepToo]);
    await store.putAlbum(
      album.copyWith(
        name: listing.name.isEmpty ? null : listing.name,
        shared: listing.shared,
        checkedMs: nowMs(),
        problem: whole ? AlbumProblem.none : AlbumProblem.incomplete,
        held: held,
      ),
    );
  }

  /// The person said yes to removing exactly [ids].
  Future<Released> approveRemoval(String albumId, Set<String> ids) async {
    await _dropMembers(albumId, ids);
    return settle();
  }

  /// The person wants to keep the files: they stay where they are and are theirs from now on.
  Future<void> keepRemoved(String albumId, Set<String> ids) async {
    final dropped = await _dropMembers(albumId, ids);
    final wanted = <String>{
      for (final album in await store.albums())
        for (final a in await store.members(album.id)) a.checksum,
    };
    for (final a in dropped) {
      if (wanted.contains(a.checksum)) continue;
      final id = (await store.file(a.checksum))?.mediaId;
      if (id != null) await store.markOwn(id);
      await store.deleteFile(a.checksum);
    }
  }

  Future<List<AlbumAsset>> _dropMembers(String albumId, Set<String> ids) async {
    final album = await _album(albumId);
    if (album == null) return const <AlbumAsset>[];
    // Only what was asked about: an answer to an older question cannot take anything newer.
    final agreed = ids.intersection(album.held);
    final members = await store.members(albumId);
    await store.setMembers(albumId, [
      for (final a in members)
        if (!agreed.contains(a.id)) a,
    ]);
    await store.putAlbum(album.copyWith(held: album.held.difference(agreed)));
    return [
      for (final a in members)
        if (agreed.contains(a.id)) a,
    ];
  }

  /// Downloads what is waiting, newest first. Read again from the store before every file, so an
  /// album removed or added during a run counts at once.
  Future<KeepReport> download({int? deadlineMs}) async {
    final report = KeepReport();
    var done = 0;
    // Too large for the room there is now: the smaller ones behind them still come in.
    final tooLarge = <String>{};
    // Calls in a row the server did not answer. One may be that file's own trouble, two is the server.
    var silent = 0;
    bool overdue() => deadlineMs != null && nowMs() >= deadlineMs;
    // Copies on the phone that no row names, by size. Looked for again only when work appears that was
    // not there before (an album switched back on): what this run writes has its row.
    Map<int, List<DeviceFile>>? unnamed;
    var left = 0;
    while (!overdue()) {
      final due = await store.due(nowMs(), tooLarge);
      final file = due.next;
      if (file == null) break;
      if (due.count >= left) unnamed = null;
      left = due.count;
      // Nothing waiting is nothing held up.
      if (!await gate.allowed()) {
        report.block = KeepBlock.gate;
        break;
      }
      try {
        unnamed ??= await _unnamed();
        if (await _adopt(file, unnamed[file.size])) {
          done++;
          continue;
        }
        if (await device.freeBytes() < file.size * 2 + spareBytes) {
          tooLarge.add(file.checksum);
          continue;
        }
        final total = done + due.count;
        onProgress?.call(file, done, total, 0);
        var halted = false;
        final watching = Timer.periodic(watch, (_) async {
          if (!await gate.allowed()) halted = true;
        });
        final String part;
        try {
          part = await remote.fetch(
            file,
            onBytes: (n) => onProgress?.call(file, done, total, n),
            stopped: () => halted || overdue(),
          );
        } finally {
          watching.cancel();
        }
        if (!await _asked(file)) {
          await remote.discard(file.checksum);
          continue;
        }
        if (halted) {
          report.block = KeepBlock.gate;
          break;
        }
        if (overdue()) break;
        if (await device.sha1(part) != file.checksum) {
          silent = 0;
          await remote.discard(file.checksum);
          await _fail(
            file,
            const ApiException(ApiFailure.server, 'the copy was damaged'),
            report,
          );
          continue;
        }
        final written = await device.publish(part, file);
        if (await device.sha1(written.path) != file.checksum) {
          await device.delete(written.id);
          await _fail(
            file,
            const ApiException(ApiFailure.server, 'the copy was damaged'),
            report,
          );
          continue;
        }
        if (!await _settled(file, written)) {
          await device.delete(written.id);
          await remote.discard(file.checksum);
          continue;
        }
        await remote.discard(file.checksum);
        done++;
        silent = 0;
        report.downloaded++;
      } on ApiException catch (e) {
        if (e.kind == ApiFailure.auth) {
          report.block = KeepBlock.auth;
          break;
        }
        if (serverAway(e)) {
          if (!await _postpone(file, e)) await remote.discard(file.checksum);
          if (++silent >= 2) break;
          continue;
        }
        silent = 0;
        await _fail(file, e, report);
      } on Exception catch (e) {
        // The phone's side: a full disk, a name the library will not take.
        await _fail(file, ApiException(ApiFailure.server, '$e'), report);
      }
    }
    if (report.block == KeepBlock.none) {
      if (silent > 0) {
        report.block = KeepBlock.server;
      } else if (tooLarge.isNotEmpty) {
        report.block = KeepBlock.space;
      }
    }
    for (final f in await store.files()) {
      if (f.state == KeptState.waiting) report.moreWork = true;
      if (f.state == KeptState.retry) {
        report.moreWork = true;
        final next = report.nextDueMs;
        if (next == null || f.nextAttemptMs < next) {
          report.nextDueMs = f.nextAttemptMs;
        }
      }
    }
    return report;
  }

  Future<bool> _asked(KeptFile file) async =>
      await store.file(file.checksum) != null;

  Future<bool> _settled(KeptFile file, DeviceFile written) => store.updateFile(
    file.copyWith(
      state: KeptState.done,
      mediaId: written.id,
      folder: written.folder,
      modifiedMs: written.modifiedMs,
      attempts: 0,
      clearError: true,
    ),
  );

  /// A file this app already wrote with these bytes (a kill between writing and noting it, an album
  /// kept a second time) is taken back instead of fetched again.
  Future<bool> _adopt(KeptFile file, List<DeviceFile>? sameSize) async {
    if (sameSize == null) return false;
    final inItsFolderFirst = [
      ...sameSize.where((f) => f.folder == file.folder),
      ...sameSize.where((f) => f.folder != file.folder),
    ];
    for (final candidate in inItsFolderFirst) {
      // Listed a while ago: ask what it is now.
      final there = await device.stat(candidate.id);
      if (there == null || there.trashed || there.size != file.size) continue;
      if (await device.sha1(there.path) != file.checksum) continue;
      await _settled(file, there);
      sameSize.remove(candidate);
      await remote.discard(file.checksum);
      return true;
    }
    return false;
  }

  Future<Map<int, List<DeviceFile>>> _unnamed() async {
    final named = await store.mediaIds();
    final sizes = <int, List<DeviceFile>>{};
    for (final f in await device.list()) {
      if (!f.trashed && !named.contains(f.id)) {
        (sizes[f.size] ??= <DeviceFile>[]).add(f);
      }
    }
    return sizes;
  }

  /// Tried again later without spending one of the file's tries: a home server can be out of reach
  /// for days.
  Future<bool> _postpone(KeptFile file, ApiException e) => store.updateFile(
    file.copyWith(
      state: KeptState.retry,
      nextAttemptMs: nowMs() + policy.backoffMs(1),
      error: e.toString(),
    ),
  );

  Future<void> _fail(KeptFile file, ApiException e, KeepReport report) async {
    final attempts = file.attempts + 1;
    final give =
        e.kind == ApiFailure.rejected || attempts >= policy.maxAttempts;
    final there = await store.updateFile(
      file.copyWith(
        state: give ? KeptState.failed : KeptState.retry,
        attempts: attempts,
        nextAttemptMs: nowMs() + policy.backoffMs(attempts),
        error: e.toString(),
      ),
    );
    // Dropped meanwhile: nothing failed, and the unfinished copy goes with it.
    if (!there) return remote.discard(file.checksum);
    if (give) report.failed++;
  }
}
