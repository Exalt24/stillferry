import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/data/keep_store.dart';

import '../support/world.dart';

/// A file the person told Stillferry to keep after it left its album may be the only copy there is,
/// so backup and the card count it like any other photo of theirs.
void main() {
  late World w;
  setUp(() async => w = await World.create());
  tearDown(() => w.close());

  Future<void> keptFileOnPhone(int id, String album) async {
    final path = '${w.dir.path}/Pictures/Stillferry/$album/IMG_$id.jpg';
    final file = File(path);
    await file.create(recursive: true);
    await file.writeAsString('only copy $id');
    w.phone.media.add(<String, Object?>{
      'id': id,
      'name': 'IMG_$id.jpg',
      'takenMs': 1767225600000,
      'modifiedMs': 1767225600000,
      'size': 11,
      'width': 1,
      'height': 1,
      'mime': 'image/jpeg',
      'path': path,
    });
    final store = SqliteKeepStore(w.db);
    final row = (await store.files()).single;
    await store.putFile(row.copyWith(mediaId: id));
  }

  test('Keep the files puts them in the backup and its counts', () async {
    await w.signedIn(backup: true);
    await w.keptAlbum('A', ['aa'], held: {'id-aa'});
    await keptFileOnPhone(7, 'A');
    final app = w.app();
    await app.start();
    expect(app.counts.device, 0, reason: 'a kept copy is not the phone\'s own');

    final keep = await w.keep(app);
    await keep.keepRemoved('A');
    await app.refreshAll();

    expect(app.counts.device, 1);
    expect(app.counts.both, 0);
    expect(app.status.safe, isFalse);
  });

  test('a kept file somebody edited counts too', () async {
    await w.signedIn(backup: true);
    await w.keptAlbum('A', ['aa']);
    await keptFileOnPhone(7, 'A');
    final app = w.app();
    await app.start();
    expect(app.counts.device, 0);

    final store = SqliteKeepStore(w.db);
    final row = (await store.files()).single;
    await store.putFile(row.copyWith(state: KeptState.changed));
    await app.refreshAll();

    expect(app.counts.device, 1);
  });
}
