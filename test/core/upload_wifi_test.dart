import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/data/immich_http.dart';

import '../support/fakes.dart';

/// Closes the gate the moment the server has received [after] bytes of the file.
class _Gate implements RunGate {
  bool open = true;

  @override
  Future<bool> allowed() async => open;
}

/// Android 10 to 13 run the long upload in a service with no network condition of its own, so a
/// file already on its way has to be stopped by the app when Wi-Fi goes.
void main() {
  test(
    'a gate that closes while a file is going out stops that upload',
    () async {
      const size = 8 * 1024 * 1024;
      final gate = _Gate();
      var received = 0;
      var completed = false;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        if (r.uri.path == '/api/assets/bulk-upload-check') {
          await r.drain<void>();
          r.response.write(
            jsonEncode({
              'results': [
                {'id': '1', 'action': 'accept'},
              ],
            }),
          );
          await r.response.close();
          return;
        }
        try {
          // A slow line: about 1 MB a second.
          await for (final piece in r) {
            received += piece.length;
            gate.open = false;
            await Future<void>.delayed(Duration(microseconds: piece.length));
          }
          completed = true;
          r.response
            ..statusCode = HttpStatus.created
            ..write('{"id":"x","status":"created"}');
          await r.response.close();
        } on Object {
          // The phone hung up.
        }
      });
      addTearDown(() => server.close(force: true));

      final dir = await Directory.systemTemp.createTemp('wifi');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/big.mp4')
        ..writeAsBytesSync(List<int>.filled(size, 7));

      final store = MemStore();
      await store.put(
        UploadItem(
          localId: 1,
          checksum: 'a9993e364706816aba3e25717850c26c9cd0d89d',
          path: file.path,
          name: 'big.mp4',
          takenMs: 0,
          modifiedMs: 0,
        ),
      );
      final api = ImmichHttpApi(
        baseUrl: 'http://127.0.0.1:${server.port}',
        apiKey: 'k',
      );
      addTearDown(api.close);
      final engine = UploadEngine(
        store: store,
        api: api,
        gate: gate,
        nowMs: () => DateTime.now().millisecondsSinceEpoch,
      );

      final report = await engine.run();

      expect(completed, isFalse, reason: 'the whole file went anyway');
      expect(received, lessThan(size));
      expect(report.block, RunBlock.gate);
      final row = store.rows[1]!;
      expect(row.status, UploadStatus.pending);
      expect(row.attempts, 0, reason: 'a held file is not a failed one');
    },
    timeout: const Timeout(Duration(seconds: 40)),
  );
}
