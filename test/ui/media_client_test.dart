import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry_media/stillferry_media.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(MediaStoreClient.channelName);
  final calls = <MethodCall>[];

  void answer(Object? Function(MethodCall) handler) {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test(
    'permission answers map to the three states, unknown text counts as denied',
    () async {
      expect(
        MediaStoreClient.parsePermission('granted'),
        MediaPermission.granted,
      );
      expect(
        MediaStoreClient.parsePermission('permanentlyDenied'),
        MediaPermission.permanentlyDenied,
      );
      expect(
        MediaStoreClient.parsePermission('denied'),
        MediaPermission.denied,
      );
      expect(MediaStoreClient.parsePermission(null), MediaPermission.denied);
      expect(
        MediaStoreClient.parsePermission('whatever'),
        MediaPermission.denied,
      );
      answer((c) => c.method == 'requestPermission' ? 'granted' : 'denied');
      final m = MediaStoreClient();
      expect(await m.permissionStatus(), MediaPermission.denied);
      expect(await m.requestPermission(), MediaPermission.granted);
    },
  );

  test(
    'page sends offset, limit and the thread flag and decodes rows',
    () async {
      answer(
        (c) => <Object?>[
          <String, Object?>{
            'id': 42,
            'name': 'IMG_1.jpg',
            'takenMs': 1700000000000,
            'modifiedMs': 1700000001000,
            'size': 2048,
            'width': 1600,
            'height': 1200,
            'mime': 'image/jpeg',
            'path': '/sdcard/DCIM/IMG_1.jpg',
          },
        ],
      );
      final rows = await MediaStoreClient(onMainThread: true).page(10, 25);
      expect(calls.single.method, 'page');
      expect(calls.single.arguments, {
        'offset': 10,
        'limit': 25,
        'onMainThread': true,
      });
      expect(rows.single.id, 42);
      expect(rows.single.takenMs, 1700000000000);
      expect(rows.single.path, '/sdcard/DCIM/IMG_1.jpg');
      expect((await MediaStoreClient().page(0, 1)).length, 1);
      expect(calls.last.arguments['onMainThread'], false);
    },
  );

  test('thumbnail passes id and size and returns the bytes', () async {
    answer((c) => Uint8List.fromList([1, 2, 3]));
    final bytes = await MediaStoreClient().thumbnail(9, 270);
    expect(calls.single.arguments, {'id': 9, 'size': 270});
    expect(bytes, [1, 2, 3]);
  });

  test('count and a missing page answer cleanly', () async {
    answer((c) => c.method == 'count' ? 2200 : null);
    expect(await MediaStoreClient().count(), 2200);
    expect(await MediaStoreClient().page(0, 5), isEmpty);
  });
}
