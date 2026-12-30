import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/background/backlog_run.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';
import '../support/keep_fakes.dart';

/// A removal that waits for an answer, an album dropped while its files come in, and an upload that is
/// killed every time.
void main() {
  late MemKeepStore store;
  late FakeAlbums server;
  late FakePhone phone;
  late FakeClock clock;
  late KeepEngine engine;

  setUp(() {
    store = MemKeepStore();
    server = FakeAlbums();
    phone = FakePhone(server);
    clock = FakeClock();
    engine = KeepEngine(
      store: store,
      remote: server,
      device: phone,
      nowMs: clock.call,
      spareBytes: 0,
    );
  });

  Album album(String id) =>
      Album(id: id, name: id, count: 0, owned: true, shared: false);

  List<AlbumAsset> assets(String prefix, int n) => [
    for (var i = 0; i < n; i++) asset('$prefix$i'),
  ];

  Future<void> kept(List<AlbumAsset> list) async {
    server.albums['A'] = list;
    await engine.keep(album('A'), list);
    await engine.download();
  }

  Set<String> held() => store.albumRows['A']!.held;

  group('a removal waiting for an answer', () {
    test('is not carried out because new photos arrived', () async {
      final all = assets('a', 30);
      await kept(all);
      server.albums['A'] = all.sublist(18);
      await engine.sync();
      expect(held(), hasLength(18));
      server.albums['A'] = [...all.sublist(18), ...assets('n', 7)];
      await engine.sync();
      await engine.sync();
      expect(held(), hasLength(18));
      expect(phone.deleted, isEmpty);
    });

    test('is not carried out because some photos came back', () async {
      final all = assets('a', 100);
      await kept(all);
      server.albums['A'] = all.sublist(25);
      await engine.sync();
      expect(held(), hasLength(25));
      server.albums['A'] = all.sublist(20);
      await engine.sync();
      await engine.sync();
      expect(held(), {for (final a in all.sublist(0, 20)) a.id});
      expect(phone.deleted, isEmpty);
    });

    test('is still asked after the server sent part of the list', () async {
      final all = assets('a', 30);
      await kept(all);
      server.albums['A'] = all.sublist(18);
      await engine.sync();
      server.short = 2;
      await engine.sync();
      expect(held(), hasLength(18));
      server.short = 0;
      await engine.sync();
      expect(held(), hasLength(18));
      expect(phone.deleted, isEmpty);
    });
  });

  group('stop keeping while a file is coming in', () {
    Future<void> waiting() async {
      server.albums['A'] = [asset('x')];
      await engine.keep(album('A'), server.albums['A']!);
    }

    Future<void> nothingLeft() async {
      expect(store.fileRows, isEmpty);
      expect(phone.mine, isEmpty);
      expect(server.parts, isEmpty);
    }

    test('during the download', () async {
      await waiting();
      server.onFetch = () async => engine.remove('A');
      await engine.download();
      await nothingLeft();
      // Not even for a moment in the library.
      expect(phone.written, isEmpty);
    });

    test('when the download then fails', () async {
      await waiting();
      server.onFetch = () async {
        await engine.remove('A');
        server.fetchFault = ApiFailure.server;
        throw const ApiException(ApiFailure.server, 'cut');
      };
      await engine.download();
      await nothingLeft();
    });

    test('when the server then stops answering', () async {
      await waiting();
      server.onFetch = () async {
        await engine.remove('A');
        throw const ApiException(ApiFailure.network, 'cut');
      };
      await engine.download();
      await nothingLeft();
    });

    test('just after the file entered the library', () async {
      await waiting();
      phone.onPublish = () async => engine.remove('A');
      await engine.download();
      await nothingLeft();
    });
  });

  Future<List<String>> order(List<UploadItem> rows) async {
    final queue = MemStore();
    for (final row in rows) {
      await queue.put(row);
    }
    final api = _Records(FakeServer());
    await UploadEngine(store: queue, api: api, nowMs: clock.call).run();
    return api.sent;
  }

  UploadItem row(int id, String checksum, {int leased = 0, String? url}) =>
      UploadItem(
        localId: id,
        checksum: checksum,
        path: '/$id',
        name: checksum,
        takenMs: id,
        modifiedMs: id,
        leasedMs: leased,
        uploadUrl: url,
      );

  test('a cut off upload that can carry on keeps its place', () async {
    expect(await order([row(1, 'old'), row(2, 'new', leased: 5, url: '/u')]), [
      'new',
      'old',
    ]);
    expect(await order([row(1, 'old'), row(2, 'new', leased: 5)]), [
      'old',
      'new',
    ]);
  });

  test('a refused key does not move a file to the back', () async {
    final queue = MemStore();
    await queue.put(row(2, 'new'));
    await UploadEngine(
      store: queue,
      api: FakeApi(FakeServer(), FixedPlan(Fault.auth)),
      nowMs: clock.call,
    ).run();
    expect((await queue.items()).single.leasedMs, 0);
  });

  test('a run ended by switching backup off says so', () async {
    final queue = MemStore();
    await queue.put(row(1, 'one'));
    final run = BacklogRun(
      prepare: () async {},
      ping: () async {},
      engine: UploadEngine(
        store: queue,
        api: _Records(FakeServer()),
        nowMs: clock.call,
        gate: _Closed(),
      ),
      nowMs: clock.call,
      report: (_, _, _) {},
      held: () async => Hold.off,
    );
    final end = await run.run();
    expect((end.title, end.ok), ('Backup off', true));
  });

  test('a video killed on every try does not block the older photos', () async {
    final rows = MemStore();
    final remote = FakeServer();
    final api = _DiesOn('video', remote);
    final uploads = UploadEngine(store: rows, api: api, nowMs: clock.call);
    await uploads.enqueue([
      localAsset(1, checksum: 'photo', takenMs: 1000),
      localAsset(2, checksum: 'video', takenMs: 2000),
    ], {});
    for (var run = 0; run < 3; run++) {
      await uploads.recoverStale();
      try {
        await uploads.run();
      } on ProcessKilled {
        // Android ended the job.
      }
    }
    expect(remote.byChecksum.keys, contains('photo'));
  });
}

class _Closed implements RunGate {
  @override
  Future<bool> allowed() async => false;
}

class _Records extends FakeApi {
  _Records(FakeServer server) : super(server, FixedPlan(Fault.none));

  final List<String> sent = <String>[];

  @override
  Future<UploadOutcome> upload(
    UploadRequest request, {
    Future<void> Function(String? uploadUrl)? onUploadUrl,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  }) {
    sent.add(request.checksum);
    return super.upload(request);
  }
}

class _DiesOn extends FakeApi {
  _DiesOn(this.checksum, FakeServer server)
    : super(server, FixedPlan(Fault.none));

  final String checksum;

  @override
  Future<UploadOutcome> upload(
    UploadRequest request, {
    Future<void> Function(String? uploadUrl)? onUploadUrl,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  }) {
    if (request.checksum == checksum) throw const ProcessKilled();
    return super.upload(request);
  }
}
