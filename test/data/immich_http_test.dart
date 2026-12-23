import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/immich_http.dart';

ImmichHttpApi apiWith(MockClient c, {Duration? timeout}) => ImmichHttpApi(
  baseUrl: 'http://10.0.2.2:2283/',
  apiKey: 'KEY',
  client: c,
  timeout: timeout ?? const Duration(seconds: 5),
);

Future<ApiException> failure(Future<Object?> f) async {
  try {
    await f;
  } on ApiException catch (e) {
    return e;
  }
  fail('expected an ApiException');
}

void main() {
  late Directory dir;
  late File photo;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stillferry_http_');
    photo = File('${dir.path}/IMG_1.jpg')
      ..writeAsBytesSync(List<int>.generate(3000, (i) => i % 251));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  const request = CheckRequest(7, 'a9993e364706816aba3e25717850c26c9cd0d89d');

  group('status codes', () {
    test('map to what the queue should do', () {
      expect(ImmichHttpApi.failureFor(401), ApiFailure.auth);
      expect(ImmichHttpApi.failureFor(403), ApiFailure.auth);
      for (final s in [408, 429, 500, 502, 503]) {
        expect(ImmichHttpApi.failureFor(s), ApiFailure.server, reason: '$s');
      }
      for (final s in [400, 404, 413, 415, 422]) {
        expect(ImmichHttpApi.failureFor(s), ApiFailure.rejected, reason: '$s');
      }
    });

    test(
      'a socket error is a network failure and a slow server a timeout',
      () async {
        final net = apiWith(
          MockClient((r) async => throw const SocketException('reset')),
        );
        expect(
          (await failure(net.checkBulk([request]))).kind,
          ApiFailure.network,
        );
        final slow = apiWith(
          MockClient((r) async {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return http.Response('{}', 200);
          }),
          timeout: const Duration(milliseconds: 20),
        );
        expect(
          (await failure(slow.checkBulk([request]))).kind,
          ApiFailure.timeout,
        );
      },
    );
  });

  group('checkBulk', () {
    test(
      'posts ids and checksums with the key and reads accept and reject',
      () async {
        late http.Request seen;
        final api = apiWith(
          MockClient((r) async {
            seen = r;
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'id': '7',
                    'action': 'reject',
                    'reason': 'duplicate',
                    'assetId': 'srv-1',
                  },
                  {'id': '8', 'action': 'accept'},
                ],
              }),
              200,
            );
          }),
        );
        final v = await api.checkBulk([request, const CheckRequest(8, 'bb')]);
        expect(
          seen.url.toString(),
          'http://10.0.2.2:2283/api/assets/bulk-upload-check',
        );
        expect(seen.method, 'POST');
        expect(seen.headers['x-api-key'], 'KEY');
        expect(jsonDecode(seen.body), {
          'assets': [
            {'id': '7', 'checksum': request.checksum},
            {'id': '8', 'checksum': 'bb'},
          ],
        });
        expect(v[0].accept, isFalse);
        expect(v[0].remoteId, 'srv-1');
        expect(v[0].id, 7);
        expect(v[1].accept, isTrue);
      },
    );

    test('a 401 is an auth failure carrying the status', () async {
      final api = apiWith(
        MockClient((r) async => http.Response('{"message":"bad key"}', 401)),
      );
      final e = await failure(api.checkBulk([request]));
      expect(e.kind, ApiFailure.auth);
      expect(e.status, 401);
    });

    // Immich 4.0.1 answers an empty list with a 500, which made Connect fail against a real server.
    test('never sends an empty list, also when probing the key', () async {
      final sent = <int>[];
      final api = apiWith(
        MockClient((r) async {
          final assets = (jsonDecode(r.body) as Map)['assets'] as List;
          sent.add(assets.length);
          return assets.isEmpty
              ? http.Response('{"message":"Internal server error"}', 500)
              : http.Response('{"results":[]}', 200);
        }),
      );
      expect(await api.checkBulk(const <CheckRequest>[]), isEmpty);
      await api.probeUpload();
      expect(sent, <int>[1]);
    });
  });

  group('upload', () {
    UploadRequest req() => UploadRequest(
      localId: 1,
      path: photo.path,
      name: 'IMG_1.jpg',
      takenMs: DateTime.utc(2026, 11, 3, 9, 30).millisecondsSinceEpoch,
      modifiedMs: DateTime.utc(2026, 11, 3, 9, 31).millisecondsSinceEpoch,
      checksum: request.checksum,
    );

    test(
      'sends the file and dates as multipart with the checksum header',
      () async {
        late http.Request seen;
        final api = apiWith(
          MockClient((r) async {
            seen = r;
            return http.Response('{"id":"new-1","status":"created"}', 201);
          }),
        );
        final out = await api.upload(req());
        expect(seen.url.toString(), 'http://10.0.2.2:2283/api/assets');
        expect(seen.headers['x-api-key'], 'KEY');
        expect(seen.headers['x-immich-checksum'], request.checksum);
        expect(seen.headers['content-type'], startsWith('multipart/form-data'));
        final body = latin1.decode(seen.bodyBytes);
        expect(body, contains('name="assetData"'));
        expect(body, contains('filename="IMG_1.jpg"'));
        expect(body, contains('name="fileCreatedAt"'));
        expect(body, contains('2026-11-03T09:30:00.000Z'));
        expect(body, contains('2026-11-03T09:31:00.000Z'));
        expect(
          body,
          isNot(contains('deviceAssetId')),
          reason: 'v3 has no device asset id field',
        );
        expect(out.remoteId, 'new-1');
        expect(out.duplicate, isFalse);
      },
    );

    test('a 200 means the server already had it', () async {
      final api = apiWith(
        MockClient(
          (r) async => http.Response('{"id":"old","status":"duplicate"}', 200),
        ),
      );
      final out = await api.upload(req());
      expect(out.duplicate, isTrue);
      expect(out.remoteId, 'old');
    });

    test('a 5xx is retryable and a 415 is not', () async {
      final bad = apiWith(MockClient((r) async => http.Response('boom', 503)));
      expect((await failure(bad.upload(req()))).kind, ApiFailure.server);
      final nope = apiWith(
        MockClient((r) async => http.Response('unsupported', 415)),
      );
      expect((await failure(nope.upload(req()))).kind, ApiFailure.rejected);
    });
  });

  group('listRemote', () {
    test('turns base64 checksums to hex and follows nextPage', () async {
      final pages = <int>[];
      final api = apiWith(
        MockClient((r) async {
          final page =
              (jsonDecode(r.body) as Map<String, Object?>)['page']! as int;
          pages.add(page);
          return http.Response(
            jsonEncode({
              'assets': {
                'items': [
                  {
                    'id': 'r$page',
                    'checksum': 'qZk+NkcGgWq6PiVxeFDCbJzQ2J0=',
                    'originalFileName': 'a$page.jpg',
                    'fileCreatedAt': '2026-11-03T09:30:00.000Z',
                  },
                ],
                'nextPage': page < 2 ? '${page + 1}' : null,
              },
            }),
            200,
          );
        }),
      );
      final all = await api.listRemote(pageSize: 1);
      expect(pages, [1, 2]);
      expect(all.map((a) => a.remoteId), ['r1', 'r2']);
      expect(all.first.checksum, 'a9993e364706816aba3e25717850c26c9cd0d89d');
      expect(
        all.first.takenMs,
        DateTime.utc(2026, 11, 3, 9, 30).millisecondsSinceEpoch,
      );
    });

    test('hexFromBase64 pads single digit bytes', () {
      expect(
        ImmichHttpApi.hexFromBase64(base64.encode([0, 1, 15, 16, 255])),
        '00010f10ff',
      );
    });
  });

  test('serverVersion reads the version from /server/about', () async {
    final api = apiWith(
      MockClient((r) async {
        expect(r.url.path, '/api/server/about');
        return http.Response('{"version":"v3.4.2"}', 200);
      }),
    );
    expect(await api.serverVersion(), 'v3.4.2');
  });
}
