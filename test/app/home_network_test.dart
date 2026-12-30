import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/background/upload_job.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/core/keep_engine.dart';

import '../support/world.dart';

/// A server on plain HTTP gets the key only on a network the person uses it on. The background job
/// runs on every unmetered network, a café's included.
void main() {
  late World w;
  setUp(() async => w = await World.create());
  tearDown(() => w.close());

  Future<void> somethingToDo() async {
    await w.signedIn(backup: true);
    await w.photo(1, 'a photo');
    await w.keptAlbum('A', ['aa'], state: KeptState.waiting);
  }

  test('the background job says nothing to a stranger\'s network', () async {
    await somethingToDo();
    w.phone.homeNetwork = false;

    await runUploadJob(database: w.db, media: w.media);

    expect(w.server.seen, isEmpty);
  });

  test('the long run says nothing to a stranger\'s network', () async {
    await somethingToDo();
    w.phone.homeNetwork = false;

    final said = await w.longRun();

    expect(w.server.seen, isEmpty);
    expect(said.title, 'Waiting for your home network');
  });

  test('at home the background job carries on', () async {
    await somethingToDo();

    await runUploadJob(database: w.db, media: w.media);

    expect(w.server.seen, isNotEmpty);
  });

  test(
    'naming this network lets the app carry on, and it is remembered',
    () async {
      await somethingToDo();
      w.phone.homeNetwork = false;
      final app = w.app();
      await app.start();
      expect(app.awayFromHome, isTrue);
      expect(app.status.headline, 'Waiting for your home network');

      w.phone.network = 'café';
      // From here the phone says yes for a network it was told about.
      w.phone.homeNetwork = true;
      await app.trustThisNetwork();

      expect(app.awayFromHome, isFalse);
      expect(await w.settings.homeNetworks(), contains('café'));
    },
  );

  test(
    'connecting names the network, and another address forgets it',
    () async {
      final app = w.app();
      await app.start();
      await app.connect(w.server.url, 'key', allowUnencrypted: true);
      expect(await w.settings.homeNetworks(), ['home']);

      await w.settings.saveServer(
        ServerConfig(url: 'http://nas.local:2283', apiKey: 'key'),
      );
      expect(await w.settings.homeNetworks(), isEmpty);
    },
  );

  test('a server on https is used on any network', () async {
    final app = w.app();
    w.phone.homeNetwork = false;
    expect(
      await keyMayTravel(app.settings, app.media, 'https://photos.example.com'),
      isTrue,
    );
    expect(
      await keyMayTravel(app.settings, app.media, 'http://192.168.1.4:2283'),
      isFalse,
    );
  });

  test('opening the app on a stranger\'s network asks nothing', () async {
    await somethingToDo();
    w.phone.homeNetwork = false;
    final app = w.app();
    await app.start();
    final keep = await w.keep(app);
    await keep.start();
    await app.refreshAll();

    expect(w.server.seen, isEmpty);
  });
}
