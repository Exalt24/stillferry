import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';
import '../support/keep_fakes.dart';

class _Closed implements RunGate {
  @override
  Future<bool> allowed() async => false;
}

void main() {
  late MemKeepStore store;
  late FakeAlbums server;
  late FakePhone phone;
  late FakeClock clock;

  KeepEngine engine({RunGate gate = const AlwaysAllowed(), int spare = 0}) =>
      KeepEngine(
        store: store,
        remote: server,
        device: phone,
        nowMs: clock.call,
        gate: gate,
        spareBytes: spare,
        policy: const RetryPolicy(baseMs: 1000, maxAttempts: 3),
      );

  setUp(() {
    store = MemKeepStore();
    server = FakeAlbums();
    phone = FakePhone(server);
    clock = FakeClock();
  });

  Album album(String id) =>
      Album(id: id, name: id, count: 0, owned: true, shared: false);

  List<AlbumAsset> assets(String prefix, int n) => [
    for (var i = 0; i < n; i++) asset('$prefix$i'),
  ];

  Future<KeepEngine> kept(String id, List<AlbumAsset> list) async {
    server.albums[id] = list;
    final e = engine();
    await e.keep(album(id), list);
    await e.download();
    return e;
  }

  Set<String> onPhone() => {for (final f in phone.mine.values) f.content};

  test('keeping an album puts every file in its folder, verified', () async {
    await kept('Family', assets('a', 3));
    expect(onPhone(), {'a0', 'a1', 'a2'});
    expect(phone.mine.values.map((f) => f.folder).toSet(), {'Family'});
    expect(store.fileRows.values.map((f) => f.state).toSet(), {KeptState.done});
    expect(server.parts, isEmpty);
  });

  test(
    'a photo in two kept albums is saved once and stays for the other',
    () async {
      final e = await kept('One', [asset('x'), asset('y')]);
      await kept('Two', [asset('x')]);
      expect(phone.mine.length, 2);
      final released = await e.remove('One');
      expect(released.deleted, 1);
      expect(released.bytes, 100);
      expect(onPhone(), {'x'});
      // It moved to the folder of the album that still wants it.
      expect(phone.mine.values.single.folder, 'Two');
    },
  );

  test('an edited file is not moved to the other album folder', () async {
    final e = await kept('One', [asset('x')]);
    await kept('Two', [asset('x')]);
    phone.mine.values.single.content = 'edited';
    await e.remove('One');
    expect(phone.mine.values.single.folder, 'One');
    expect(onPhone(), {'edited'});
  });

  test(
    'files left behind during a run are taken back, not fetched again',
    () async {
      final two = [asset('x'), asset('y')];
      final e = await kept('Two', two);
      final one = assets('a', 2);
      server.albums['One'] = one;
      await e.keep(album('One'), one);
      // While the run is going the person keeps the files of a held removal, and the items come back.
      server.onFetch = () async {
        server.onFetch = null;
        final row = (await store.albums()).singleWhere((a) => a.id == 'Two');
        await store.putAlbum(row.copyWith(held: {for (final a in two) a.id}));
        await e.keepRemoved('Two', {for (final a in two) a.id});
        await e.keep(album('Two'), two);
      };
      await e.download();
      expect(server.fetches, 4);
      expect(phone.mine.length, 4);
    },
  );

  test('a photo the phone already has is not downloaded', () async {
    phone.others = {'a0'};
    await kept('A', assets('a', 2));
    expect(onPhone(), {'a1'});
    expect(store.fileRows['a0']!.state, KeptState.elsewhere);
  });

  test('an edited file is left alone when its album goes', () async {
    final e = await kept('A', assets('a', 2));
    final file = phone.mine.values.first;
    final was = file.content;
    file
      ..content = 'edited'
      ..modifiedMs = 9;
    await e.check();
    expect(store.fileRows[was]!.state, KeptState.changed);
    await e.remove('A');
    expect(onPhone(), {'edited'});
    expect(phone.deletedEdited, 0);
  });

  test('an edit no check has seen yet is still not deleted', () async {
    final e = await kept('A', [asset('a0')]);
    phone.mine.values.single.content = 'edited';
    final released = await e.remove('A');
    expect(released.left, 1);
    expect(onPhone(), {'edited'});
  });

  test('a removed file is not fetched again until asked', () async {
    final e = await kept('A', assets('a', 2));
    phone.mine.values.first.trashed = true;
    await e.check();
    expect(
      store.fileRows.values.where((f) => f.state == KeptState.lost).length,
      1,
    );
    await e.sync();
    final before = server.fetches;
    await e.download();
    expect(server.fetches, before);
    expect(await e.fetchAgain('A'), 1);
    await e.download();
    expect(server.fetches, before + 1);
  });

  test('asking again on one album leaves the others removed', () async {
    final e = await kept('A', assets('a', 1));
    await kept('B', assets('b', 1));
    for (final f in phone.mine.values) {
      f.trashed = true;
    }
    await e.check();
    expect(await e.fetchAgain('A'), 1);
    expect(store.fileRows['a0']!.state, KeptState.waiting);
    expect(store.fileRows['b0']!.state, KeptState.lost);
  });

  test('a file restored from the trash counts again', () async {
    final e = await kept('A', [asset('a0')]);
    phone.mine.values.single.trashed = true;
    await e.check();
    phone.mine.values.single.trashed = false;
    await e.check();
    expect(store.fileRows['a0']!.state, KeptState.done);
  });

  test('additions arrive and a small removal is applied', () async {
    final e = await kept('A', assets('a', 4));
    server.albums['A'] = [...assets('a', 3), asset('new')];
    await e.sync();
    await e.download();
    expect(onPhone(), {'a0', 'a1', 'a2', 'new'});
  });

  for (final fault in <ApiFailure>[
    ApiFailure.network,
    ApiFailure.timeout,
    ApiFailure.server,
    ApiFailure.rejected,
    ApiFailure.notImmich,
    ApiFailure.certificate,
  ]) {
    test('a ${fault.name} answer removes nothing', () async {
      final e = await kept('A', assets('a', 3));
      server.listingFault = fault;
      await e.sync();
      expect(phone.deleted, isEmpty);
      expect(store.memberRows['A']!.length, 3);
      expect(
        store.albumRows['A']!.problem,
        fault == ApiFailure.rejected
            ? AlbumProblem.gone
            : AlbumProblem.unreachable,
      );
    });
  }

  test('a refused key stops the sync and removes nothing', () async {
    final e = await kept('A', assets('a', 3));
    server.listingFault = ApiFailure.auth;
    await expectLater(e.sync(), throwsA(isA<ApiException>()));
    expect(phone.deleted, isEmpty);
  });

  test('an empty album asks before anything goes', () async {
    final e = await kept('A', [asset('a0')]);
    server.albums['A'] = <AlbumAsset>[];
    await e.sync();
    expect(phone.deleted, isEmpty);
    expect(store.albumRows['A']!.held, {'id-a0'});
  });

  test('a deleted album removes nothing and says so', () async {
    final e = await kept('A', assets('a', 3));
    server.albums.remove('A');
    await e.sync();
    expect(store.albumRows['A']!.problem, AlbumProblem.gone);
    expect(phone.mine.length, 3);
  });

  test('a list shorter than the album count removes nothing', () async {
    final e = await kept('A', assets('a', 10));
    server.short = 1;
    await e.sync();
    expect(phone.deleted, isEmpty);
    expect(store.albumRows['A']!.problem, AlbumProblem.incomplete);
  });

  test('the line for asking is more than 20 or more than half', () {
    expect(removalAsks(0, 0), isFalse);
    expect(removalAsks(2, 4), isFalse);
    expect(removalAsks(3, 4), isTrue);
    expect(removalAsks(20, 100), isFalse);
    expect(removalAsks(21, 100), isTrue);
  });

  test(
    'a large removal waits, and yes removes exactly what was asked',
    () async {
      final e = await kept('A', assets('a', 30));
      server.albums['A'] = assets('a', 5);
      await e.sync();
      expect(phone.deleted, isEmpty);
      final asked = store.albumRows['A']!.held;
      expect(asked.length, 25);
      // More vanishes after the question: the old yes must not cover it.
      server.albums['A'] = assets('a', 4);
      await e.sync();
      await e.approveRemoval('A', asked);
      expect(phone.mine.length, 5);
      expect(store.albumRows['A']!.held, {'id-a4'});
    },
  );

  test('keeping the removed files leaves them for good', () async {
    final e = await kept('A', assets('a', 30));
    server.albums['A'] = assets('a', 5);
    await e.sync();
    await e.keepRemoved('A', store.albumRows['A']!.held);
    await e.sync();
    expect(phone.mine.length, 30);
    expect(store.fileRows.length, 5);
    await e.remove('A');
    expect(phone.mine.length, 25);
  });

  test('items that come back drop the question', () async {
    final e = await kept('A', assets('a', 30));
    server.albums['A'] = assets('a', 1);
    await e.sync();
    server.albums['A'] = assets('a', 30);
    await e.sync();
    expect(store.albumRows['A']!.held, isEmpty);
    expect(phone.deleted, isEmpty);
  });

  test('a yes for ids that were never asked about removes nothing', () async {
    final e = await kept('A', assets('a', 3));
    await e.approveRemoval('A', {'id-a0', 'id-a1'});
    expect(phone.deleted, isEmpty);
    expect(store.memberRows['A']!.length, 3);
  });

  test(
    'an album removed while the server is answering stays removed',
    () async {
      final e = await kept('A', assets('a', 3));
      server.onListing = () => store.deleteAlbum('A');
      await e.sync();
      expect(store.albumRows, isEmpty);
      expect(phone.mine, isEmpty);
    },
  );

  test(
    'a kill after writing takes the file back instead of writing it twice',
    () async {
      server.albums['A'] = [asset('a0')];
      final e = engine();
      await e.keep(album('A'), server.albums['A']!);
      phone.killAfterPublish = true;
      await expectLater(e.download(), throwsA(isA<PhoneDied>()));
      await e.download();
      expect(phone.mine.length, 1);
      expect(server.fetches, 1);
      expect(store.fileRows['a0']!.state, KeptState.done);
    },
  );

  test('keeping an album again takes its files back', () async {
    await kept('A', assets('a', 2));
    // Signed out: the notes are gone, the files stay.
    store = MemKeepStore();
    final before = server.fetches;
    await kept('A', assets('a', 2));
    expect(server.fetches, before);
    expect(phone.mine.length, 2);
  });

  test('a damaged download is not published', () async {
    server.damage = true;
    await kept('A', [asset('a0')]);
    // Caught before it enters the library, so no app ever sees it.
    expect(phone.written, isEmpty);
    expect(phone.mine, isEmpty);
    expect(store.fileRows['a0']!.state, KeptState.retry);
    server.damage = false;
    clock.now += 1000;
    await engine().download();
    expect(onPhone(), {'a0'});
  });

  test('a server error waits, then gives up after the last try', () async {
    server.fetchFault = ApiFailure.server;
    await kept('A', [asset('a0')]);
    expect(store.fileRows['a0']!.nextAttemptMs, clock.now + 1000);
    for (var i = 0; i < 3; i++) {
      clock.now += 100000;
      await engine().download();
    }
    expect(store.fileRows['a0']!.state, KeptState.failed);
  });

  test('a short phone stops the run without spending a try', () async {
    server.albums['A'] = [asset('a0', size: 1000)];
    phone.free = 2500;
    final e = engine(spare: 600);
    await e.keep(album('A'), server.albums['A']!);
    final report = await e.download();
    expect(report.block, KeepBlock.space);
    expect(store.fileRows['a0']!.attempts, 0);
    expect(server.fetches, 0);
  });

  test('the cost counts only what the phone does not have', () async {
    await kept('A', [asset('a0', size: 100)]);
    phone.others = {'b'};
    phone.free = 5000;
    final cost = await engine(spare: 10).cost([
      asset('a0', size: 100),
      asset('b', size: 200),
      asset('c', size: 300),
      asset('c', size: 300),
      asset('d', size: 50),
    ]);
    expect(cost.add, 350);
    expect(cost.need, 350 + 300 + 10);
    expect(cost.free, 5000);
  });

  test('a closed gate downloads nothing', () async {
    server.albums['A'] = [asset('a0')];
    final e = engine(gate: _Closed());
    await e.keep(album('A'), server.albums['A']!);
    final report = await e.download();
    expect(report.block, KeepBlock.gate);
    expect(report.moreWork, isTrue);
    expect(server.fetches, 0);
  });

  test('folder names are safe for a file system and never shared', () {
    expect(folderFor('Trip: 2024/25', const []), 'Trip 2024 25');
    expect(folderFor('..', const []), 'Album');
    expect(folderFor('family', const ['Family']), 'family 2');
    expect(folderFor('Family', const ['Family', 'Family 2']), 'Family 3');
    expect(folderFor('x' * 80, const []).length, 60);
  });
}
