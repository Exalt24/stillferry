import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/core/backup_status.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/ui/app.dart';
import 'package:stillferry/ui/backup_page.dart';
import 'package:stillferry/ui/connect_page.dart';
import 'package:stillferry/ui/not_backed_up_page.dart';
import 'package:stillferry/ui/thumbnail_cache.dart';

import '../support/fakes.dart';

Widget host(Widget child, {double textScale = 1}) => MaterialApp(
  theme: appTheme(Brightness.dark),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: child,
    ),
  ),
);

void main() {
  testWidgets('the card shows one action and the list link', (tester) async {
    StatusAction? pressed;
    var listed = 0;
    await tester.pumpWidget(
      host(
        StatusCard(
          status: statusFor(
            const BackupFacts(connected: true, files: 4, onServer: 1),
          ),
          onAction: (a) => pressed = a,
          onShowList: () => listed++,
        ),
      ),
    );
    expect(find.text('3 files not on your server'), findsOneWidget);
    await tester.tap(find.text('Back up now'));
    await tester.tap(find.text('See which'));
    expect(pressed, StatusAction.backUp);
    expect(listed, 1);
  });

  testWidgets('it fits a narrow phone at twice the text size', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final facts in const [
      BackupFacts(files: 100000),
      BackupFacts(connected: true, files: 100000, onServer: 2, running: true),
      BackupFacts(connected: true, files: 5, onServer: 5, verified: true),
    ]) {
      await tester.pumpWidget(
        host(
          SingleChildScrollView(
            child: StatusCard(
              status: statusFor(facts),
              onAction: (_) {},
              onShowList: () {},
            ),
          ),
          textScale: 2,
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('the list names each missing file and why', (tester) async {
    final cache = ThumbnailCache(
      source: TinyPngSource(),
      options: CacheOptions.fromBuild(),
    );
    await tester.pumpWidget(
      host(
        PendingList(
          cache: cache,
          files: const [
            PendingFile(
              TimelineItem(
                key: 'L1',
                takenMs: 1700000000000,
                name: 'VID_1.mp4',
                state: SyncState.localOnly,
                localId: 1,
              ),
              'Gave up: too large for the server',
            ),
          ],
        ),
      ),
    );
    expect(find.text('VID_1.mp4'), findsOneWidget);
    expect(find.textContaining('too large for the server'), findsOneWidget);
    await tester.pumpWidget(host(PendingList(cache: cache, files: const [])));
    expect(
      find.text('Everything on this phone is on your server.'),
      findsOneWidget,
    );
  });

  test('a fingerprint is printed the way openssl prints it', () {
    expect(CertificateDialog.grouped('0aff10'), '0A:FF:10');
    expect(
      CertificateDialog.inLines('000102030405060708'),
      '00:01:02:03:04:05:06:07\n08',
    );
  });
}
