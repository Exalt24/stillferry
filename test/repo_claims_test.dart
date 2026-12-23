import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/data/server_url.dart';

/// Files of the repository that have to agree with the app: the launcher icon and the public pages.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const res = 'android/app/src/main/res';

  for (final layer in ['foreground', 'monochrome']) {
    test(
      'the $layer layer of the icon stays in the circle a launcher shows',
      () async {
        final xml = File('$res/mipmap-anydpi-v26/ic_launcher.xml')
            .readAsStringSync();
        final inset = RegExp(
          '<$layer>\\s*<inset[^>]*android:inset="([0-9.]+)%"',
        ).firstMatch(xml);
        expect(inset, isNotNull);
        final scale = 1 - 2 * double.parse(inset!.group(1)!) / 100;
        final codec = await ui.instantiateImageCodec(
          File('$res/mipmap-xxxhdpi/ic_launcher_$layer.png').readAsBytesSync(),
        );
        final image = (await codec.getNextFrame()).image;
        final Uint8List rgba = (await image.toByteData())!.buffer.asUint8List();
        var radius = 0.0;
        for (var y = 0; y < image.height; y++) {
          for (var x = 0; x < image.width; x++) {
            if (rgba[(y * image.width + x) * 4 + 3] <= 16) continue;
            radius = max(
              radius,
              sqrt(
                pow(x + 0.5 - image.width / 2, 2) +
                    pow(y + 0.5 - image.height / 2, 2),
              ),
            );
          }
        }
        // 66 of the layer's 108dp across, on a 432 pixel layer.
        expect(radius * scale, lessThanOrEqualTo(132));
        expect(radius * scale, greaterThan(110), reason: 'shrunk too far');
      },
    );
  }

  test('the public pages describe the address the app actually picks', () {
    expect(ServerUrl.parse('192.168.1.10:2283').url, startsWith('http://'));
    for (final page in ['README.md', 'docs/privacy.html']) {
      final text = File(page).readAsStringSync();
      expect(text, isNot(contains('HTTPS by default')), reason: page);
      expect(text, contains('read as'), reason: page);
    }
  });

  test('the store listing points at files that exist and matches backup', () {
    final listing = File('docs/play/listing.md').readAsStringSync();
    for (final m in RegExp(r'`((?:brand|docs)/[^`]+)`').allMatches(listing)) {
      final path = m.group(1)!;
      expect(
        path.endsWith('/')
            ? Directory(path).existsSync()
            : File(path).existsSync(),
        isTrue,
        reason: path,
      );
    }
    expect(listing, contains('brand/icons/play-store-icon.png'));
    expect(listing, contains('which is the default, or everything'));
    expect(listing, isNot(contains('send new photos from this phone')));
  });

  String read(String path) =>
      File(path).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

  test('every page about removals names rules that stop matching', () {
    for (final page in [
      'README.md',
      'docs/privacy.html',
      'lib/ui/help_page.dart',
    ]) {
      expect(read(page), contains('stop matching'), reason: page);
    }
  });

  test('the privacy page promises no notification for the periodic check', () {
    final page = read('docs/privacy.html');
    expect(page, contains('runs without a notification'));
    expect(page, isNot(contains('removed later')));
  });

  test('the folders of tests the README names exist', () {
    for (final m in RegExp(
      r'`((?:test|integration_test|android|packages|server|tools)/[^` ]*/)`',
    ).allMatches(read('README.md'))) {
      expect(Directory(m.group(1)!).existsSync(), isTrue, reason: m.group(1));
    }
  });

  test('the README names every core file that does I/O', () {
    final readme = read('README.md');
    for (final file in Directory('lib/core').listSync().whereType<File>()) {
      if (!file.readAsStringSync().contains("import 'dart:io'")) continue;
      expect(readme, contains(file.uri.pathSegments.last), reason: file.path);
    }
  });
}
