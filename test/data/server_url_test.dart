import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/data/server_url.dart';

void main() {
  test('an address without a scheme gets https, or http on a home network', () {
    expect(
      ServerUrl.parse('photos.example.com').url,
      'https://photos.example.com',
    );
    expect(
      ServerUrl.parse(' 192.168.1.10:2283 ').url,
      'http://192.168.1.10:2283',
    );
    expect(ServerUrl.parse('nas.local:2283').unencrypted, isTrue);
  });

  test('a trailing slash and /api are dropped, a path prefix stays', () {
    expect(
      ServerUrl.parse('https://x.example.com/api/').url,
      'https://x.example.com',
    );
    expect(
      ServerUrl.parse('https://x.example.com/immich/api').url,
      'https://x.example.com/immich',
    );
  });

  test('plain http is refused outside a home network', () {
    final r = ServerUrl.parse('http://photos.example.com');
    expect(r.problem, isNotNull);
    expect(r.unencrypted, isFalse);
    expect(ServerUrl.parse('http://8.8.8.8:2283').problem, isNotNull);
  });

  test('text that is not an address says so instead of throwing', () {
    for (final bad in [
      '',
      '   ',
      'ftp://x.example.com',
      'http://',
      'my server',
      'https://a:b@host',
    ]) {
      expect(ServerUrl.parse(bad).problem, isNotNull, reason: bad);
    }
  });

  test('which hosts count as local', () {
    for (final h in [
      '10.0.2.2',
      '172.16.0.1',
      '172.31.255.1',
      '192.168.0.5',
      '100.64.0.1',
      'localhost',
      'nas',
      'photos.lan',
      '::1',
      'fd00::1',
    ]) {
      expect(ServerUrl.isLocalHost(h), isTrue, reason: h);
    }
    for (final h in [
      '172.32.0.1',
      '172.15.0.1',
      '100.128.0.1',
      '11.0.0.1',
      'example.com',
      '2001:db8::1',
      '',
    ]) {
      expect(ServerUrl.isLocalHost(h), isFalse, reason: h);
    }
  });
}
