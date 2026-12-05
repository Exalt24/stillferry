import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/sha1.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('stillferry_sha1_'));
  tearDown(() => dir.deleteSync(recursive: true));

  File write(String name, List<int> bytes) =>
      File('${dir.path}/$name')..writeAsBytesSync(bytes);

  // Published SHA-1 test vectors (FIPS 180 and the common fox sentence).
  final vectors = <String, (List<int>, String)>{
    'empty': (<int>[], 'da39a3ee5e6b4b0d3255bfef95601890afd80709'),
    'abc': ('abc'.codeUnits, 'a9993e364706816aba3e25717850c26c9cd0d89d'),
    'fox': (
      'The quick brown fox jumps over the lazy dog'.codeUnits,
      '2fd4e1c67a2d28fced849ee1bb76e7391b93eb12',
    ),
    'million a': (
      List<int>.filled(1000000, 0x61),
      '34aa973cd4c4daa4f61eeb2bdbad27316534016f',
    ),
  };

  group('SHA-1 of a file', () {
    vectors.forEach((name, v) {
      test('matches the published vector: $name', () async {
        final f = write(name, v.$1);
        expect(await sha1HexOfFile(f.path), v.$2);
        expect(sha1HexOfFileSync(f.path), v.$2);
        final r = await hashFilesInIsolate([HashJob(1, f.path)]);
        expect(r.single.checksum, v.$2);
      });
    });

    test('is right on both sides of the chunk boundary', () async {
      const chunk = 256 * 1024;
      final rng = Random(5);
      for (final size in <int>[
        chunk - 1,
        chunk,
        chunk + 1,
        2 * chunk,
        2 * chunk + 17,
      ]) {
        final bytes = List<int>.generate(size, (_) => rng.nextInt(256));
        final f = write('s$size', bytes);
        final expected = sha1.convert(bytes).toString();
        expect(sha1HexOfFileSync(f.path), expected, reason: 'sync $size');
        expect(await sha1HexOfFile(f.path), expected, reason: 'stream $size');
      }
    });

    test(
      'a missing file is reported on its own result, the batch still finishes',
      () async {
        final ok = write('ok', 'abc'.codeUnits);
        final r = await hashFilesInIsolate([
          HashJob(1, '${dir.path}/missing'),
          HashJob(2, ok.path),
        ]);
        expect(r[0].checksum, isEmpty);
        expect(r[0].error, isNotNull);
        expect(r[1].checksum, 'a9993e364706816aba3e25717850c26c9cd0d89d');
        expect(r.map((e) => e.key), [1, 2]);
      },
    );
  });
}
