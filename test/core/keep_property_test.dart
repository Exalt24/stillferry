import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';
import '../support/keep_fakes.dart';

/// Random worlds: albums that change and vanish, a server that fails, a person who edits and deletes,
/// a process that dies. Whatever happens, only unchanged files this app wrote are deleted, a failed
/// answer deletes nothing, a large removal waits for a yes, and once the faults stop the phone holds
/// what the albums ask for.
void main() {
  test('400 random worlds', () async {
    for (var seed = 0; seed < 400; seed++) {
      await _world(seed);
    }
  });
}

Future<void> _world(int seed) async {
  final rng = Random(seed);
  final store = MemKeepStore();
  final server = FakeAlbums();
  final phone = FakePhone(server);
  final clock = FakeClock();
  const albumIds = <String>['A', 'B', 'C'];
  final pool = <AlbumAsset>[for (var i = 0; i < 80; i++) asset('c$i')];
  List<AlbumAsset> some() => (List<AlbumAsset>.of(
    pool,
  )..shuffle(rng)).take(rng.nextInt(rng.nextBool() ? 6 : 50)).toList();
  for (final id in albumIds) {
    server.albums[id] = some();
  }
  KeepEngine engine() => KeepEngine(
    store: store,
    remote: server,
    device: phone,
    nowMs: clock.call,
    spareBytes: 0,
    policy: const RetryPolicy(baseMs: 10, maxAttempts: 1000),
  );

  Future<void> syncStep() async {
    final before = phone.deleted.length;
    final had = {
      for (final a in store.albumRows.keys) a: await store.members(a),
    };
    final fault = rng.nextInt(4) == 0
        ? ApiFailure.values[rng.nextInt(ApiFailure.values.length)]
        : null;
    server.listingFault = fault;
    server.short = fault == null && rng.nextInt(8) == 0 ? 1 : 0;
    try {
      await engine().sync();
    } on ApiException catch (e) {
      expect(e.kind, ApiFailure.auth, reason: 'seed $seed');
    }
    if (fault != null) {
      // Settling what was already decided may free files, a failed answer may not decide more.
      for (final entry in had.entries) {
        expect(
          (await store.members(entry.key)).map((a) => a.id).toSet(),
          entry.value.map((a) => a.id).toSet(),
          reason: 'seed $seed: a failed answer changed an album',
        );
      }
      expect(phone.deleted.length, before, reason: 'seed $seed');
    } else {
      for (final entry in had.entries) {
        final now = {for (final a in await store.members(entry.key)) a.id};
        final gone = entry.value.where((a) => !now.contains(a.id)).length;
        expect(
          removalAsks(gone, entry.value.length),
          isFalse,
          reason: 'seed $seed: $gone of ${entry.value.length} went unasked',
        );
      }
    }
    server.listingFault = null;
    server.short = 0;
  }

  for (var step = 0; step < 60; step++) {
    clock.now += rng.nextInt(100);
    final id = albumIds[rng.nextInt(albumIds.length)];
    switch (rng.nextInt(12)) {
      case 0:
        final list = server.albums[id];
        if (list != null) {
          await engine().keep(
            Album(
              id: id,
              name: id,
              count: list.length,
              owned: true,
              shared: false,
            ),
            list,
          );
        }
      case 1:
        await engine().remove(id);
      case 2:
        server.albums[id] = some();
      case 3:
        if (rng.nextInt(3) == 0) server.albums.remove(id);
      case 4:
      case 5:
        await syncStep();
      case 6:
      case 7:
        server.fetchFault = rng.nextInt(4) == 0 ? ApiFailure.network : null;
        server.damage = rng.nextInt(10) == 0;
        phone.killAfterPublish = rng.nextInt(10) == 0;
        try {
          await engine().download();
        } on PhoneDied {
          // The next step is a new process.
        }
        phone.killAfterPublish = false;
        server.fetchFault = null;
        server.damage = false;
      case 8:
        if (phone.mine.isNotEmpty) {
          final f = phone.mine.values.elementAt(rng.nextInt(phone.mine.length));
          switch (rng.nextInt(3)) {
            case 0:
              f
                ..content = 'edit$step'
                ..modifiedMs = 100 + step;
            case 1:
              f.trashed = true;
            case 2:
              phone.mine.remove(f.id);
          }
        }
      case 9:
        await engine().check();
      case 10:
        final album = store.albumRows[id];
        if (album != null && album.held.isNotEmpty) {
          if (rng.nextBool()) {
            await engine().approveRemoval(id, album.held);
          } else {
            await engine().keepRemoved(id, album.held);
          }
        }
      case 11:
        phone.others = rng.nextInt(3) == 0
            ? {for (final a in some().take(5)) a.checksum}
            : <String>{};
    }
    expect(phone.deletedEdited, 0, reason: 'seed $seed: deleted an edit');
    expect(
      phone.deleted.every(phone.written.containsKey),
      isTrue,
      reason: 'seed $seed',
    );
  }

  // The faults stop.
  await engine().check();
  await engine().sync();
  await engine().fetchAgain();
  clock.now += 1 << 30;
  await engine().download();

  final wanted = <String>{
    for (final a in store.albumRows.keys)
      for (final m in await store.members(a)) m.checksum,
  };
  expect(store.fileRows.keys.toSet(), wanted, reason: 'seed $seed: rows');
  for (final row in store.fileRows.values) {
    expect(
      row.state,
      anyOf(KeptState.done, KeptState.elsewhere, KeptState.changed),
      reason: 'seed $seed: ${row.checksum}',
    );
    if (row.state == KeptState.done) {
      expect(
        phone.mine[row.mediaId]?.content,
        row.checksum,
        reason: 'seed $seed: ${row.checksum} is not on the phone',
      );
    }
  }
  final done = [
    for (final row in store.fileRows.values)
      if (row.state == KeptState.done) row.mediaId,
  ];
  expect(done.toSet().length, done.length, reason: 'seed $seed: shared file');
}
