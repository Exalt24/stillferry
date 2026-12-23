import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/immich_http.dart';
import 'package:stillferry/data/keep_io.dart';

/// Rules over the calls of Immich v4.0.1: POST /search/metadata, GET /people and /people/{id}.
ImmichKeepRemote remote(Future<http.Response> Function(http.Request) handler) =>
    ImmichKeepRemote(
      ImmichHttpApi(
        baseUrl: 'http://server',
        apiKey: 'k',
        client: MockClient(handler),
      ),
      Directory.systemTemp,
    );

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

http.Response found(List<String> ids, {String? cursor}) => json({
  'assets': {
    'items': [
      for (final id in ids)
        {
          'id': id,
          'checksum': base64.encode(List<int>.filled(20, id.length)),
          'originalFileName': '$id.jpg',
          'type': 'IMAGE',
          'fileCreatedAt': '2024-03-14T02:30:00.000Z',
          'visibility': 'timeline',
          'isTrashed': false,
          'exifInfo': {'fileSizeInByte': 5},
        },
    ],
    'nextCursor': cursor,
  },
});

void main() {
  test('favourites are searched for and counted from every page', () async {
    final asked = <Map<String, Object?>>[];
    final listing = await remote((r) async {
      expect(r.url.path, '/api/search/metadata');
      final body = jsonDecode(r.body) as Map<String, Object?>;
      asked.add(body);
      return body.containsKey('cursor')
          ? found(['b'])
          : found(['a'], cursor: 'next');
    }).listing(favouritesRule);
    expect(listing.name, 'Favourites');
    expect(listing.count, 2);
    expect(listing.assets.map((a) => a.id), ['a', 'b']);
    expect(asked.every((b) => b['isFavorite'] == true), isTrue);
    expect(asked.first.containsKey('albumIds'), isFalse);
  });

  test('a person is named by the server and searched for by id', () async {
    final listing = await remote((r) async {
      if (r.url.path == '/api/people/p1') return json({'name': 'Lola'});
      expect((jsonDecode(r.body) as Map)['personIds'], ['p1']);
      return found(['a']);
    }).listing(personRule('p1'));
    expect(listing.name, 'Lola');
  });

  test('a key without person.read keeps the name it had', () async {
    final listing = await remote((r) async {
      if (r.url.path == '/api/people/p1') return http.Response('no', 403);
      return found(['a']);
    }).listing(personRule('p1'));
    expect(listing.name, '');
    expect(listing.assets, hasLength(1));
  });

  test('a person the server no longer knows is gone, not empty', () async {
    final call = remote((r) async => http.Response('no', 400))
        .listing(personRule('p1'));
    await expectLater(
      call,
      throwsA(
        isA<ApiException>().having((e) => e.kind, 'kind', ApiFailure.rejected),
      ),
    );
  });

  test('only people with a name are listed, page after page', () async {
    final api = ImmichHttpApi(
      baseUrl: 'http://server',
      apiKey: 'k',
      client: MockClient((r) async {
        final first = r.url.queryParameters['page'] == '1';
        return json({
          'people': [
            {'id': first ? '1' : '3', 'name': first ? 'Ana' : 'Ben'},
            if (first) {'id': '2', 'name': ''},
          ],
          'hasNextPage': first,
        });
      }),
    );
    expect((await api.people()).map((p) => p.name), ['Ana', 'Ben']);
  });
}
