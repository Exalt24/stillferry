import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/immich_http.dart';

/// A small stand-in for Immich v4's /api/uploads on a real socket, so the request bytes are real.
class StandInServer {
  StandInServer(this.server) {
    server.listen(_handle);
  }

  final HttpServer server;
  final List<int> received = <int>[];
  final List<String> log = <String>[];
  int length = 0;

  /// Drop the connection after this many patches, once.
  int? cutAtPatch;
  int patches = 0;
  bool hasUploads = true;

  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> _handle(HttpRequest r) async {
    final path = r.uri.path;
    log.add('${r.method} $path');
    final res = r.response;
    if (!hasUploads && path.startsWith('/api/uploads')) {
      res.statusCode = 404;
    } else if (r.method == 'POST' && path == '/api/uploads') {
      length = int.parse(r.headers.value('upload-length')!);
      received.clear();
      res.statusCode = 201;
      res.headers.set('location', '/api/uploads/u1');
    } else if (r.method == 'GET' && path == '/api/uploads/u1') {
      res.statusCode = 204;
      res.headers.set('upload-offset', '${received.length}');
    } else if (r.method == 'PATCH' && path == '/api/uploads/u1') {
      patches++;
      final offset = int.parse(r.headers.value('upload-offset')!);
      final body = await r.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      if (offset != received.length) {
        res.statusCode = 409;
        res.headers.set('upload-offset', '${received.length}');
      } else if (patches == cutAtPatch) {
        (await res.detachSocket(writeHeaders: false)).destroy();
        return;
      } else {
        received.addAll(body);
        if (r.headers.value('upload-complete') == '?1') {
          res.statusCode = 200;
          res.write(jsonEncode({'id': 'big-1', 'status': 'created'}));
        } else {
          res.statusCode = 204;
          res.headers.set('upload-offset', '${received.length}');
        }
      }
    } else if (r.method == 'POST' && path == '/api/assets') {
      await r.drain<void>();
      res.statusCode = 201;
      res.write(jsonEncode({'id': 'small-1', 'status': 'created'}));
    } else {
      res.statusCode = 404;
    }
    await res.close();
  }
}

void main() {
  test('a chunked answer is complete at its last chunk, without the close', () {
    const head =
        'HTTP/1.1 104 Upload Resumption Supported\r\nLocation: /a\r\n\r\n'
        'HTTP/1.1 201 Created\r\nLocation: /api/uploads/1\r\n'
        'Transfer-Encoding: chunked\r\n\r\n';
    http.Response? parse(String body) =>
        ImmichHttpApi.parseResponse(latin1.encode('$head$body'));
    expect(parse(''), isNull);
    expect(parse('4\r\nab'), isNull);
    expect(parse('4\r\nabcd\r\n'), isNull);
    expect(parse('0\r\n\r\n')!.body, '');
    expect(parse('4\r\nabcd\r\n2\r\nef\r\n0\r\n\r\n')!.body, 'abcdef');
    expect(parse('0\r\n\r\n')!.headers['location'], '/api/uploads/1');
  });

  late Directory dir;
  late File file;
  late List<int> bytes;
  late StandInServer server;
  late ImmichHttpApi api;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('stillferry_resume_');
    bytes = List<int>.generate(10000, (i) => (i * 7) % 251);
    file = File('${dir.path}/VID_1.mp4')..writeAsBytesSync(bytes);
    server = StandInServer(await HttpServer.bind('127.0.0.1', 0));
    api = ImmichHttpApi(
      baseUrl: server.url,
      apiKey: 'KEY',
      resumableAbove: 4000,
      chunkBytes: 4000,
    );
  });
  tearDown(() async {
    api.close();
    await server.server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  UploadRequest request({String? url}) => UploadRequest(
    localId: 1,
    path: file.path,
    name: 'VID_1.mp4',
    takenMs: 1700000000000,
    modifiedMs: 1700000000000,
    checksum: sha1.convert(bytes).toString(),
    uploadUrl: url,
  );

  test('a large file goes in pieces and arrives byte for byte', () async {
    final urls = <String?>[];
    final progress = <int>[];
    final out = await api.upload(
      request(),
      onUploadUrl: (u) async => urls.add(u),
      onProgress: (sent, total) => progress.add(sent),
    );
    expect(out.remoteId, 'big-1');
    expect(server.received, bytes);
    expect(server.patches, 3);
    expect(urls, ['/api/uploads/u1', null]);
    expect(progress.last, 10000);
  });

  test(
    'after a dropped connection the next try sends only what is missing',
    () async {
      server.cutAtPatch = 2;
      String? saved;
      await expectLater(
        api.upload(request(), onUploadUrl: (u) async => saved = u),
        throwsA(
          isA<ApiException>().having((e) => e.kind, 'kind', ApiFailure.network),
        ),
      );
      expect(saved, '/api/uploads/u1');
      expect(server.received.length, 4000);
      server.log.clear();
      final progress = <int>[];
      final out = await api.upload(
        request(url: saved),
        onProgress: (sent, total) => progress.add(sent),
      );
      expect(out.remoteId, 'big-1');
      expect(server.received, bytes);
      expect(server.log.where((l) => l == 'POST /api/uploads'), isEmpty);
      expect(progress.first, greaterThan(4000));
    },
  );

  test('a server without /uploads gets one ordinary upload', () async {
    server.hasUploads = false;
    final out = await api.upload(request());
    expect(out.remoteId, 'small-1');
  });

  test('a small file is sent in one request', () async {
    file.writeAsBytesSync(<int>[1, 2, 3]);
    final out = await api.upload(request());
    expect(out.remoteId, 'small-1');
    expect(server.log, ['POST /api/assets']);
  });

  group('wire formats', () {
    test('an interim 104 answer is skipped', () {
      final r = ImmichHttpApi.parseResponse(
        latin1.encode(
          'HTTP/1.1 104 Upload Resumption Supported\r\n\r\n'
          'HTTP/1.1 201 Created\r\nLocation: /api/uploads/x\r\nContent-Length: 0\r\n\r\n',
        ),
      );
      expect(r!.statusCode, 201);
      expect(r.headers['location'], '/api/uploads/x');
    });

    test('a half received answer is waited for', () {
      expect(
        ImmichHttpApi.parseResponse(
          latin1.encode('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nab'),
        ),
        isNull,
      );
    });

    test('file names outside ascii and with quotes survive the header', () {
      expect(ImmichHttpApi.structuredString('a "b".jpg'), r'"a \"b\".jpg"');
      expect(ImmichHttpApi.structuredString('año.jpg'), '%"a%c3%b1o.jpg"');
      expect(ImmichHttpApi.structuredString('a\r\nb'), '%"a%0d%0ab"');
    });

    test('the digest is the checksum in base64', () {
      expect(
        ImmichHttpApi.reprDigest('a9993e364706816aba3e25717850c26c9cd0d89d'),
        'sha=:qZk+NkcGgWq6PiVxeFDCbJzQ2J0=:',
      );
    });
  });
}
