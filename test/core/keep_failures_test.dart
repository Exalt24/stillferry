import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';
import '../support/keep_fakes.dart';

/// A server that is away and a phone that is short of room.
void main() {
  late MemKeepStore store;
  late FakeAlbums server;
  late FakePhone phone;
  late FakeClock clock;

  KeepEngine engine() => KeepEngine(
    store: store,
    remote: server,
    device: phone,
    nowMs: clock.call,
    spareBytes: 0,
    policy: const RetryPolicy(baseMs: 1000, maxAttempts: 3),
  );

  setUp(() {
    store = MemKeepStore();
    server = FakeAlbums();
    phone = FakePhone(server);
    clock = FakeClock();
  });

  Future<void> keep(String id, List<AlbumAsset> list) async {
    server.albums[id] = list;
    await engine().keep(
      Album(id: id, name: id, count: 0, owned: true, shared: false),
      list,
    );
  }

  for (final fault in <ApiException>[
    const ApiException(ApiFailure.network, 'no route'),
    const ApiException(ApiFailure.timeout, 'slow'),
    const ApiException(ApiFailure.certificate, 'another network'),
    const ApiException(ApiFailure.notImmich, 'a hotel page'),
    const ApiException(ApiFailure.server, 'proxy', 502),
  ]) {
    test('a server away (${fault.message}) spends no tries', () async {
      await keep('A', [for (var i = 0; i < 6; i++) asset('a$i')]);
      final away = _Away(server, fault);
      for (var i = 0; i < 40; i++) {
        clock.now += 1000000;
        final report = await KeepEngine(
          store: store,
          remote: away,
          device: phone,
          nowMs: clock.call,
          spareBytes: 0,
          policy: const RetryPolicy(baseMs: 1000, maxAttempts: 3),
        ).download();
        expect(report.block, KeepBlock.server);
        expect(report.failed, 0);
      }
      // Two unanswered calls end a run: the rest are not tried against a silent server.
      expect(away.calls, 80);
      expect(store.fileRows.values.map((f) => f.attempts).toSet(), {0});
      expect(
        store.fileRows.values.where((f) => f.state == KeptState.failed),
        isEmpty,
      );
      clock.now += 1000000;
      await engine().download();
      expect(phone.mine.length, 6);
    });
  }

  test('one file the connection drops on does not stop the others', () async {
    await keep('A', [asset('bad', takenMs: 9), asset('good', takenMs: 1)]);
    final report = await KeepEngine(
      store: store,
      remote: _Away(
        server,
        const ApiException(ApiFailure.network, 'reset'),
        only: 'bad',
      ),
      device: phone,
      nowMs: clock.call,
      spareBytes: 0,
    ).download();
    expect(report.downloaded, 1);
    expect(report.block, KeepBlock.none);
    expect(store.fileRows['bad']!.state, KeptState.retry);
  });

  test('a file too large for the room is passed over', () async {
    await keep('A', [
      asset('huge', size: 5000, takenMs: 9),
      asset('small', size: 100, takenMs: 1),
    ]);
    phone.free = 1000;
    final report = await engine().download();
    expect(report.downloaded, 1);
    expect(report.block, KeepBlock.space);
    expect(store.fileRows['small']!.state, KeptState.done);
    expect(store.fileRows['huge']!.state, KeptState.waiting);
    expect(store.fileRows['huge']!.attempts, 0);
  });

  test('the cost counts what other albums are still waiting for', () async {
    await keep('A', [asset('waits', size: 700)]);
    phone.free = 1000;
    final cost = await engine().cost([asset('new', size: 400)]);
    expect(cost.add, 400);
    expect(cost.waiting, 700);
    // Both, and the larger of them twice while it is being copied.
    expect(cost.need, 400 + 700 + 700);
    final same = await engine().cost([asset('waits', size: 700)]);
    expect(same.waiting, 0);
    expect(same.need, 1400);
  });
}

/// Fails every fetch, or only the one named.
class _Away implements KeepRemote {
  _Away(this.server, this.fault, {this.only});

  final FakeAlbums server;
  final ApiException fault;
  final String? only;
  int calls = 0;

  @override
  Future<String> fetch(
    KeptFile file, {
    void Function(int received)? onBytes,
    bool Function()? stopped,
  }) {
    if (only != null && file.checksum != only) return server.fetch(file);
    calls++;
    throw fault;
  }

  @override
  Future<AlbumListing> listing(String albumId) => server.listing(albumId);

  @override
  Future<void> discard(String checksum) => server.discard(checksum);
}
