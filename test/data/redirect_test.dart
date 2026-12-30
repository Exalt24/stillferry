import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/immich_http.dart';

/// The key goes to the address the person typed and nowhere else.
void main() {
  late HttpServer front;
  late HttpServer elsewhere;
  final List<String?> keysSeenElsewhere = <String?>[];

  setUp(() async {
    keysSeenElsewhere.clear();
    elsewhere = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    elsewhere.listen((r) async {
      keysSeenElsewhere.add(r.headers.value('x-api-key'));
      r.response.write('{"version":"v4.0.1","assets":{"items":[]}}');
      await r.response.close();
    });
    front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    front.listen((r) async {
      await r.drain<void>();
      r.response
        ..statusCode = HttpStatus.movedTemporarily
        ..headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${elsewhere.port}${r.uri}',
        );
      await r.response.close();
    });
  });

  tearDown(() async {
    await front.close(force: true);
    await elsewhere.close(force: true);
  });

  test('a redirect is never followed with the key', () async {
    final api = ImmichHttpApi(
      baseUrl: 'http://127.0.0.1:${front.port}',
      apiKey: 'secret',
    );
    addTearDown(api.close);
    final dir = await Directory.systemTemp.createTemp('redirect');
    addTearDown(() => dir.delete(recursive: true));

    Future<void> attempt(Future<Object?> Function() call) async {
      try {
        await call();
      } on ApiException {
        // Refusing the answer is right. Following it is what must not happen.
      }
    }

    await attempt(api.serverVersion);
    await attempt(api.albums);
    await attempt(() => api.get(api.thumbnailUrl('a')));
    await attempt(() => api.downloadOriginal('a', File('${dir.path}/a.part')));
    await attempt(api.listRemote);

    expect(keysSeenElsewhere, isEmpty);
  });

  test('a redirect says where the server sends the person', () async {
    final api = ImmichHttpApi(
      baseUrl: 'http://127.0.0.1:${front.port}',
      apiKey: 'secret',
    );
    addTearDown(api.close);
    await expectLater(
      api.serverVersion(),
      throwsA(
        isA<ApiException>()
            .having((e) => e.kind, 'kind', ApiFailure.notImmich)
            .having((e) => e.status, 'status', 302),
      ),
    );
  });
}
