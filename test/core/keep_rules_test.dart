import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/keep_controller.dart';

import '../support/fakes.dart';
import '../support/keep_fakes.dart';

/// A gate that closes after a while, as when Wi-Fi drops in the middle of a large video.
class _Switch implements RunGate {
  bool open = true;

  @override
  Future<bool> allowed() async => open;
}

/// A download that takes its time and gives up when asked to.
class _Slow extends FakeAlbums {
  _Slow(this.gate);

  final _Switch gate;
  bool gaveUp = false;

  @override
  Future<String> fetch(
    KeptFile file, {
    void Function(int received)? onBytes,
    bool Function()? stopped,
  }) async {
    gate.open = false;
    for (var i = 0; i < 200 && !(stopped?.call() ?? false); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    gaveUp = stopped?.call() ?? false;
    return super.fetch(file);
  }
}

void main() {
  late MemKeepStore store;
  late FakeAlbums server;
  late FakePhone phone;
  late FakeClock clock;
  int? limit;

  KeepEngine engine() => KeepEngine(
    store: store,
    remote: server,
    device: phone,
    nowMs: clock.call,
    spareBytes: 0,
    cap: () async => limit,
  );

  setUp(() {
    store = MemKeepStore();
    server = FakeAlbums();
    phone = FakePhone(server);
    clock = FakeClock();
    limit = null;
  });

  Album album(String id) =>
      Album(id: id, name: id, count: 0, owned: true, shared: false);

  Future<KeepEngine> kept(String id, List<AlbumAsset> list) async {
    server.albums[id] = list;
    final e = engine();
    await e.keep(album(id), list);
    await e.download();
    return e;
  }

  Set<String> onPhone() => {for (final f in phone.mine.values) f.content};
  KeptState state(String c) => store.fileRows[c]!.state;

  List<AlbumAsset> three() => [
    asset('old', takenMs: 1),
    asset('mid', takenMs: 2),
    asset('new', takenMs: 3),
  ];

  test('under a limit the newest come and the oldest are left out', () async {
    limit = 250;
    await kept('A', three());
    expect(onPhone(), {'mid', 'new'});
    expect(state('old'), KeptState.capped);
  });

  test(
    'a lower limit frees the oldest, a higher one brings them back',
    () async {
      final e = await kept('A', three());
      expect(await e.capPreview(100), (files: 2, bytes: 200));
      expect(onPhone(), {'old', 'mid', 'new'}, reason: 'a preview only counts');
      limit = 100;
      await e.settle();
      expect(onPhone(), {'new'});
      expect(
        [state('old'), state('mid')],
        [KeptState.capped, KeptState.capped],
      );
      limit = null;
      await e.settle();
      await e.download();
      expect(onPhone(), {'old', 'mid', 'new'});
    },
  );

  test('a newer item pushes the oldest out', () async {
    limit = 200;
    final e = await kept('A', [
      asset('old', takenMs: 1),
      asset('mid', takenMs: 2),
    ]);
    server.albums['A'] = three();
    await e.sync();
    await e.download();
    expect(onPhone(), {'mid', 'new'});
    expect(state('old'), KeptState.capped);
  });

  test('a limit never deletes a file the person edited', () async {
    final e = await kept('A', three());
    phone.mine.values.firstWhere((f) => f.content == 'old').content = 'mine';
    limit = 100;
    await e.settle();
    expect(onPhone(), {'mine', 'new'});
    expect(state('old'), KeptState.changed);
  });

  test('removing an album gives its room to what was left out', () async {
    limit = 200;
    final e = await kept('New', [
      asset('n1', takenMs: 9),
      asset('n2', takenMs: 8),
    ]);
    await kept('Old', [asset('o', takenMs: 1)]);
    expect(state('o'), KeptState.capped);
    await e.remove('New');
    await e.download();
    expect(onPhone(), {'o'});
  });

  test('cost under a limit asks for no more room than the limit', () async {
    limit = 150;
    final cost = await engine().cost([
      asset('a', size: 100),
      asset('b', size: 100),
      asset('c', size: 100),
    ]);
    expect(cost.add, 300);
    expect(cost.need, 250);
  });

  test('a file an album and a rule both ask for lives in the album', () async {
    final e = await kept(favouritesRule, [asset('x')]);
    await kept('Family', [asset('x')]);
    await e.settle();
    expect(phone.mine.values.single.folder, 'Family');
    final views = keptViews(await store.albums(), {
      for (final a in await store.albums()) a.id: await store.members(a.id),
    }, await store.files());
    final rule = views.firstWhere((v) => v.album.id == favouritesRule);
    expect(rule.inOtherFolder, 1);
    expect(views.firstWhere((v) => v.album.id == 'Family').inOtherFolder, 0);
  });

  test('a rule that answers with nothing asks before removing', () async {
    final e = await kept(favouritesRule, [asset('x'), asset('y')]);
    server.albums[favouritesRule] = [];
    await e.sync();
    expect(onPhone(), {'x', 'y'});
    expect(store.albumRows[favouritesRule]!.held, {'id-x', 'id-y'});
  });

  test('a gate that closes stops the file coming in', () async {
    final gate = _Switch();
    final slow = _Slow(gate);
    slow.albums['A'] = [asset('big')];
    final e = KeepEngine(
      store: store,
      remote: slow,
      device: FakePhone(slow),
      nowMs: clock.call,
      gate: gate,
      spareBytes: 0,
      watch: const Duration(milliseconds: 5),
    );
    await e.keep(album('A'), slow.albums['A']!);
    final report = await e.download();
    expect(slow.gaveUp, isTrue);
    expect(report.block, KeepBlock.gate);
    expect(state('big'), KeptState.waiting);
  });

  test('a kept item is shown from the phone where there is a file', () {
    final files = [
      for (final s in KeptState.values)
        KeptFile(
          checksum: s.name,
          assetId: s.name,
          name: s.name,
          mime: 'image/jpeg',
          takenMs: 0,
          size: 1,
          folder: 'A',
          state: s,
          mediaId: s.index,
        ),
    ];
    final items = keptItems(
      [for (final s in KeptState.values) asset(s.name)],
      files,
      {'elsewhere': 77},
    );
    final ids = {for (final i in items) i.asset.checksum: i.mediaId};
    expect(ids, {
      'waiting': null,
      'retry': null,
      'done': KeptState.done.index,
      'failed': null,
      'elsewhere': 77,
      'lost': null,
      'changed': KeptState.changed.index,
      'capped': null,
    });
  });

  test('months before stays inside the shorter month', () {
    expect(
      monthsBefore(DateTime.utc(2026, 3, 31), 1),
      DateTime.utc(2026, 2, 28),
    );
    expect(
      monthsBefore(DateTime.utc(2026, 1, 15), 3),
      DateTime.utc(2025, 10, 15),
    );
    expect(
      monthsBefore(DateTime.utc(2026, 12, 23), 12),
      DateTime.utc(2025, 12, 23),
    );
  });

  test('each rule asks the server its own question', () {
    final now = DateTime.utc(2026, 12, 23);
    expect(searchFilter('abc', now), {
      'albumIds': ['abc'],
    });
    expect(searchFilter(favouritesRule, now), {'isFavorite': true});
    expect(searchFilter(monthsRule(3), now), {
      'takenAfter': '2026-09-23T00:00:00.000Z',
    });
    expect(searchFilter(personRule('p1'), now), {
      'personIds': ['p1'],
    });
    expect(ruleName(monthsRule(1)), 'Last month');
    expect(ruleName(monthsRule(6)), 'Last 6 months');
    expect(ruleName(favouritesRule), 'Favourites');
    expect(rulePerson(favouritesRule), isNull);
  });
}
