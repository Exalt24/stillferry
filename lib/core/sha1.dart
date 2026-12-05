import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

/// SHA-1 of a file as lower case hex, read in 256 KiB chunks so a large file never sits in memory
/// whole. Runs on the calling isolate: use [hashFilesInIsolate] from UI code.
Future<String> sha1HexOfFile(String path) async {
  final sink = _DigestSink();
  final input = sha1.startChunkedConversion(sink);
  await for (final chunk in File(path).openRead()) {
    input.add(chunk);
  }
  input.close();
  return sink.value!.toString();
}

/// Same digest, read synchronously. Only the "main isolate" baseline of the frame test uses it.
String sha1HexOfFileSync(String path) {
  final raf = File(path).openSync();
  try {
    final sink = _DigestSink();
    final input = sha1.startChunkedConversion(sink);
    final buffer = List<int>.filled(256 * 1024, 0);
    while (true) {
      final n = raf.readIntoSync(buffer);
      if (n == 0) break;
      input.add(n == buffer.length ? buffer : buffer.sublist(0, n));
    }
    input.close();
    return sink.value!.toString();
  } finally {
    raf.closeSync();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// One file to hash, keyed by whatever the caller uses to find it again.
class HashJob {
  const HashJob(this.key, this.path);

  final int key;
  final String path;
}

class HashResult {
  const HashResult(this.key, this.checksum, [this.error]);

  final int key;

  /// Lower case hex SHA-1, or empty when the file could not be read.
  final String checksum;
  final String? error;
}

/// Hashes a batch of files in a separate isolate and returns the results together. The UI isolate
/// only waits for one message, so frames keep being built while the digest work runs.
Future<List<HashResult>> hashFilesInIsolate(List<HashJob> jobs) =>
    Isolate.run(() => _hashBatchSync(jobs));

List<HashResult> _hashBatchSync(List<HashJob> jobs) {
  final out = <HashResult>[];
  for (final j in jobs) {
    try {
      out.add(HashResult(j.key, sha1HexOfFileSync(j.path)));
    } on FileSystemException catch (e) {
      out.add(HashResult(j.key, '', e.message));
    }
  }
  return out;
}
