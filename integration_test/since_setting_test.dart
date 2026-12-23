import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/background/upload_job.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/data/app_db.dart';
import 'package:stillferry/data/settings.dart';
import 'package:stillferry/ui/backup_page.dart';
import 'package:stillferry/ui/connect_page.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../test/support/fakes.dart';

/// The start date as the app is wired: stored in the real database, read by the queue engine both
/// background runs build, and counted by the screen. The media library is a stand-in.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the date picked in settings narrows the queue and the card', (
    tester,
  ) async {
    final path = p.join(await getDatabasesPath(), 'since_test.db');
    await deleteDatabase(path);
    final db = await AppDb.open(path: path);
    final old = DateTime(2024, 5, 5).millisecondsSinceEpoch;
    final recent = DateTime.now().millisecondsSinceEpoch;
    await db.upsertScanned([_item(1, old), _item(2, recent)], 1);

    final controller = AppController(
      db: db,
      media: MediaStoreClient(channel: const MethodChannel('since.test')),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('since.test'),
      (call) async => call.method == 'backlogState' ? 'idle' : null,
    );
    controller.backupOn = true;
    // The upload gate reads the stored switch, as a background run does.
    await db.putSetting(SettingKeys.backupOn, '1');
    await controller.refreshTimeline();
    expect(controller.counts.device, 2);
    expect(controller.counts.leftOut, 0);

    await tester.pumpWidget(
      MaterialApp(home: BackupOptionsPage(controller: controller)),
    );
    await tester.tap(find.byKey(const ValueKey<String>('range-tile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('range-since')));
    await tester.pumpAndSettle();
    // The picker opens on today.
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final settings = AppSettings(db);
    final today = DateTime.now();
    expect(
      await settings.since(),
      DateTime(today.year, today.month, today.day),
    );
    expect(controller.counts.device, 1);
    expect(controller.counts.leftOut, 1);
    expect(find.textContaining('Older files are left out.'), findsOneWidget);
    expect((await controller.notBackedUp()).length, 2);
    expect(
      (await controller.notBackedUp()).last.reason,
      startsWith('Left out: taken before '),
    );

    final server = FakeServer();
    final engine = engineFor(
      db,
      FakeApi(server, FixedPlan(Fault.none)),
      settings,
      () => recent,
    );
    await engine.enqueue([
      localAsset(1, checksum: 'old', takenMs: old),
      localAsset(2, checksum: 'new', takenMs: recent),
    ], <String>{});
    await engine.run();
    expect(server.byChecksum.keys, ['new']);
    expect(await leftOutOf(db, settings), 1);

    await controller.setSince(null);
    expect(await settings.since(), isNull);
    expect(controller.counts.leftOut, 0);

    // The http consent error sits under the box it points at, and goes once the box is ticked.
    await tester.pumpWidget(
      MaterialApp(home: ConnectPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('server-url')),
      '192.168.1.5:2283',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('server-key')),
      'key',
    );
    await tester.pumpAndSettle();
    final connect = find.byKey(const ValueKey<String>('connect-button'));
    await tester.ensureVisible(connect);
    await tester.pumpAndSettle();
    await tester.tap(connect);
    await tester.pumpAndSettle();
    final error = find.byKey(const ValueKey<String>('connect-error'));
    final box = find.byKey(const ValueKey<String>('http-consent'));
    expect(tester.widget<Text>(error).data, contains('box above'));
    expect(tester.getTopLeft(box).dy, lessThan(tester.getTopLeft(error).dy));
    await tester.ensureVisible(box);
    await tester.pumpAndSettle();
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(error, findsNothing);

    await db.close();
    await deleteDatabase(path);
  });
}

MediaItem _item(int id, int takenMs) => MediaItem(
  id: id,
  name: 'p$id.jpg',
  takenMs: takenMs,
  modifiedMs: takenMs,
  size: 10,
  width: 1,
  height: 1,
  mime: 'image/jpeg',
  path: '/nowhere/p$id.jpg',
);
