import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/sizes.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/immich_http.dart';

/// The album calls, with answers shaped as in Immich v4.0.1's API description.
ImmichHttpApi api(Future<http.Response> Function(http.Request) handler) =>
    ImmichHttpApi(
      baseUrl: 'http://server',
      apiKey: 'k',
      client: MockClient(handler),
    );

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

Map<String, Object?> assetJson(
  String id, {
  String type = 'IMAGE',
  String visibility = 'timeline',
  bool trashed = false,
  int? size = 5,
}) => <String, Object?>{
  'id': id,
  'checksum': base64.encode(List<int>.filled(20, id.length)),
  'originalFileName': '$id.jpg',
  'originalMimeType': type == 'VIDEO' ? 'video/mp4' : 'image/jpeg',
  'type': type,
  'fileCreatedAt': '2024-03-14T02:30:00.000Z',
  'visibility': visibility,
  'isTrashed': trashed,
  'exifInfo': <String, Object?>{'fileSizeInByte': size},
};

Future<ApiException> failure(Future<Object?> call) async {
  try {
    await call;
  } on ApiException catch (e) {
    return e;
  }
  fail('no failure');
}

void main() {
  test('own and shared albums are told apart and sorted by name', () async {
    final found = await api((r) async {
      expect(r.headers['x-api-key'], 'k');
      final own = <String, Object?>{
        'id': '1',
        'albumName': 'zoo',
        'assetCount': 2,
        'shared': false,
        'albumThumbnailAssetId': 'c',
      };
      if (r.url.query == 'isOwned=true') return json([own]);
      return json([
        own,
        <String, Object?>{
          'id': '2',
          'albumName': 'Alps',
          'assetCount': 1,
          'shared': true,
          'albumThumbnailAssetId': null,
        },
      ]);
    }).albums();
    expect(found.map((a) => a.name), ['Alps', 'zoo']);
    expect(found.map((a) => a.owned), [false, true]);
    expect(found.last.coverId, 'c');
    expect(found.first.shared, isTrue);
  });

  test(
    'every page of an album is read and hidden or trashed items are left out',
    () async {
      final asked = <Object?>[];
      final found = await api((r) async {
        final body = jsonDecode(r.body) as Map<String, Object?>;
        asked.add(body['page'] ?? body['cursor']);
        expect(body['albumIds'], ['a']);
        expect(body['withExif'], isTrue);
        if (body['page'] == 1) {
          return json({
            'assets': {
              'items': [
                assetJson('one'),
                assetJson('motion', visibility: 'hidden'),
                assetJson('bin', trashed: true),
              ],
              'nextCursor': 'next',
            },
          });
        }
        return json({
          'assets': {
            'items': [
              assetJson('two', type: 'VIDEO', size: null),
              assetJson('old', visibility: 'archive'),
            ],
            'nextCursor': null,
            'nextPage': null,
          },
        });
      }).albumAssets('a');
      expect(asked, [1, 'next']);
      expect(found.map((a) => a.id), ['one', 'two', 'old']);
      expect(found[0].size, 5);
      expect(found[0].checksum, '03' * 20);
      expect(found[1].video, isTrue);
      expect(found[1].size, 0);
    },
  );

  test('a failed page fails the whole list', () async {
    var call = 0;
    final e = await failure(
      api((r) async {
        if (call++ == 0) {
          return json({
            'assets': {
              'items': [assetJson('one')],
              'nextCursor': 'next',
            },
          });
        }
        return json({'message': 'busy'}, 503);
      }).albumAssets('a'),
    );
    expect(e.kind, ApiFailure.server);
  });

  test('a deleted album is a rejected call, not an empty album', () async {
    final e = await failure(
      api((r) async => json({'message': 'Not found'}, 400)).album('gone'),
    );
    expect(e.kind, ApiFailure.rejected);
  });

  test('an album answer without a count is not trusted', () async {
    final e = await failure(
      api((r) async => json({'albumName': 'x'})).album('a'),
    );
    expect(e.kind, ApiFailure.notImmich);
  });

  test('permissions are named when a key lacks them', () async {
    final have = await api(
      (r) async => json({
        'permissions': ['asset.read', 'server.about'],
      }),
    ).permissions();
    expect(
      AppController.missingPermissions(have, AppController.keepPermissions),
      'This key is missing album.read, asset.view, asset.download',
    );
    expect(AppController.missingPermissions({'all'}, ['album.read']), isNull);
  });

  group('downloading an original', () {
    late Directory dir;
    late File part;
    final ranges = <String?>[];
    final bytes = utf8.encode('0123456789');

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('keep_http');
      part = File('${dir.path}/x.part');
      ranges.clear();
    });
    tearDown(() => dir.delete(recursive: true));

    ImmichHttpApi server({bool ignoreRange = false}) => api((r) async {
      final range = r.headers['Range'];
      ranges.add(range);
      if (range == null || ignoreRange) return http.Response.bytes(bytes, 200);
      final from = int.parse(range.split('=')[1].split('-')[0]);
      // Immich answers a range past the end with 404.
      if (from >= bytes.length) return http.Response('', 404);
      return http.Response.bytes(bytes.sublist(from), 206);
    });

    test('a part is continued', () async {
      await part.writeAsString('0123');
      await server().downloadOriginal('a', part, size: 10);
      expect(ranges, ['bytes=4-']);
      expect(await part.readAsString(), '0123456789');
    });

    test('a whole part is not asked for again', () async {
      await part.writeAsString('0123456789');
      await server().downloadOriginal('a', part, size: 10);
      expect(ranges, isEmpty);
    });

    test('a longer part starts over', () async {
      await part.writeAsString('0123456789999');
      await server().downloadOriginal('a', part, size: 10);
      expect(ranges, [null]);
      expect(await part.readAsString(), '0123456789');
    });

    test('a server that ignores the range does not double the start', () async {
      await part.writeAsString('0123');
      await server(ignoreRange: true).downloadOriginal('a', part, size: 10);
      expect(await part.readAsString(), '0123456789');
    });

    test('a refused range drops the part', () async {
      await part.writeAsString('0123456789999');
      final e = await failure(server().downloadOriginal('a', part));
      expect(e.kind, ApiFailure.server);
      expect(await part.exists(), isFalse);
    });

    test('a missing file is rejected', () async {
      final e = await failure(
        api((r) async => http.Response('', 404)).downloadOriginal('a', part),
      );
      expect(e.kind, ApiFailure.rejected);
    });

    test('a full disk is not blamed on the server', () async {
      final blocked = File('${dir.path}/missing/x.part');
      await expectLater(
        server().downloadOriginal('a', blocked, size: 10),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  test('the server type wins and the name is the fallback', () {
    expect(mimeFor('a.bin', 'video/mp4', video: true), 'video/mp4');
    expect(mimeFor('a.HEIC', null, video: false), 'image/heic');
    expect(mimeFor('a', 'application/octet-stream', video: true), 'video/mp4');
    expect(mimeFor('a.xyz', null, video: false), 'image/jpeg');
  });

  test('sizes read the way a phone prints them', () {
    expect(formatBytes(999), '999 B');
    expect(formatBytes(1500), '1.5 KB');
    expect(formatBytes(95074127), '95 MB');
    expect(formatBytes(999999999), '1.0 GB');
    expect(itemCount(1), '1 item');
  });
}
