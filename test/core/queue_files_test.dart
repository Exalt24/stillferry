import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/core/upload_engine.dart';

import '../support/fakes.dart';

/// Queued rows follow the files on the phone: moved, renamed, deleted, or one of two copies gone.
void main() {
  late MemStore store;
  late FakeServer server;
  late UploadEngine engine;
  final clock = FakeClock();

  setUp(() {
    store = MemStore();
    server = FakeServer();
    engine = UploadEngine(
      store: store,
      api: FakeApi(server, FixedPlan(Fault.none)),
      nowMs: clock.call,
    );
  });

  LocalAsset at(int id, String path, {String? checksum = 'c1'}) => LocalAsset(
    id: id,
    name: path.split('/').last,
    takenMs: 1700000000000,
    modifiedMs: 1700000000000,
    size: 10,
    width: 1,
    height: 1,
    mime: 'image/jpeg',
    path: path,
    checksum: checksum,
  );

  Future<void> fail(int id) async => store.put(
    store.rows[id]!.copyWith(
      status: UploadStatus.failed,
      attempts: 1,
      lastError: 'ApiException(rejected : cannot read file)',
    ),
  );

  List<String> rows() => [
    for (final r in store.rows.values)
      '${r.localId} ${r.path} ${r.status.name} ${r.attempts}',
  ];

  test(
    'a photo moved before it uploads is sent from where it is now',
    () async {
      await engine.enqueue([at(1, '/a/x.jpg')], {});
      await fail(1);
      await engine.enqueue([at(2, '/b/x.jpg')], {});
      expect(rows(), ['2 /b/x.jpg pending 0']);
      await engine.run();
      expect(server.creates, 1);
    },
  );

  test('a renamed photo keeps its id and gets its new path', () async {
    await engine.enqueue([at(1, '/a/x.jpg')], {});
    await fail(1);
    await engine.enqueue([at(1, '/a/y.jpg')], {});
    expect(rows(), ['1 /a/y.jpg pending 0']);
  });

  test('the other of two identical files takes over the row', () async {
    final both = [at(1, '/a/x.jpg'), at(2, '/a/copy.jpg')];
    await engine.enqueue(both, {});
    expect(store.rows.length, 1);
    await engine.enqueue([both.last], {});
    expect(rows(), ['2 /a/copy.jpg pending 0']);
  });

  test('a deleted photo leaves no row behind', () async {
    await engine.enqueue([at(1, '/a/x.jpg')], {});
    await fail(1);
    await engine.enqueue([], {});
    expect(rows(), isEmpty);
  });

  test('a file that could not be read this time keeps its row', () async {
    await engine.enqueue([at(1, '/a/x.jpg')], {});
    await fail(1);
    await engine.enqueue([at(1, '/a/x.jpg', checksum: null)], {});
    expect(rows(), ['1 /a/x.jpg failed 1']);
  });

  test('what was sent stays written down after the file is gone', () async {
    await engine.enqueue([at(1, '/a/x.jpg')], {});
    await engine.run();
    await engine.enqueue([], {});
    expect(rows(), ['1 /a/x.jpg done 0']);
  });

  test('an unchanged failed file stays failed', () async {
    await engine.enqueue([at(1, '/a/x.jpg')], {});
    await fail(1);
    await engine.enqueue([at(1, '/a/x.jpg')], {});
    expect(rows(), ['1 /a/x.jpg failed 1']);
  });
}
