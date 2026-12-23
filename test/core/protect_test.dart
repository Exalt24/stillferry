import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';

import '../support/keep_fakes.dart';

/// What a storage limit may take, and what is already on the phone.
void main() {
  late MemKeepStore store;
  late FakeAlbums server;
  late FakePhone phone;
  int? limit;

  KeepEngine engine() => KeepEngine(
    store: store,
    remote: server,
    device: phone,
    nowMs: () => 1000,
    spareBytes: 0,
    cap: () async => limit,
  );

  const album = Album(id: 'A', name: 'A', count: 3, owned: true, shared: false);
  final three = [
    asset('new', takenMs: 30),
    asset('mid', takenMs: 20),
    asset('old', takenMs: 10),
  ];

  setUp(() async {
    store = MemKeepStore();
    server = FakeAlbums()..albums['A'] = [...three];
    phone = FakePhone(server);
    limit = null;
    await engine().keep(album, three);
    await engine().download();
    expect(phone.mine.length, 3);
  });

  Set<String> onPhone() => {for (final f in phone.mine.values) f.content};

  test('a limit never takes files that left the album on the server', () async {
    server.albums['A'] = [];
    await engine().sync();
    expect(store.albumRows['A']!.held.length, 3);
    expect(await engine().capPreview(100), (files: 0, bytes: 0));
    limit = 100;
    await engine().settle();
    expect(onPhone(), {'new', 'mid', 'old'});
  });

  test('a limit never takes the files of an album that is gone', () async {
    server.albums.remove('A');
    await engine().sync();
    limit = 100;
    await engine().settle();
    expect(onPhone(), {'new', 'mid', 'old'});
  });

  test('a limit takes older files the server still lists', () async {
    server.albums['A'] = [...three];
    await engine().sync();
    expect(await engine().capPreview(100), (files: 2, bytes: 200));
    limit = 100;
    await engine().settle();
    expect(onPhone(), {'new'});
  });

  test('keeping again after sign out needs no room for files here', () async {
    store = MemKeepStore();
    phone.free = 0;
    final cost = await engine().cost(three);
    expect((cost.add, cost.need), (0, 0));
    await engine().keep(album, three);
    await engine().download();
    expect(server.fetches, 3, reason: 'nothing is fetched a second time');
    expect(store.fileRows.values.map((f) => f.state).toSet(), {KeptState.done});
  });

  test('files written under another folder are taken back too', () async {
    store = MemKeepStore();
    server.albums['B'] = [...three];
    await engine().keep(
      const Album(id: 'B', name: 'B', count: 3, owned: true, shared: false),
      three,
    );
    await engine().download();
    expect(server.fetches, 3, reason: 'nothing is fetched a second time');
  });

  test(
    'a file of the same size with other bytes is not taken for it',
    () async {
      store = MemKeepStore();
      phone.mine.values.first.content = 'someone else';
      final cost = await engine().cost(three);
      expect(cost.add, 100);
    },
  );
}
