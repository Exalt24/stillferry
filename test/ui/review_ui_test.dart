import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/keep_controller.dart';
import 'package:stillferry/ui/album_page.dart';
import 'package:stillferry/ui/backup_page.dart';
import 'package:stillferry/ui/cap_dialog.dart';
import 'package:stillferry/ui/kept_page.dart';
import 'package:stillferry/ui/settings_page.dart';
import 'package:stillferry/ui/timeline_view.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../support/fakes.dart';
import 'kept_test.dart' show FakeKeep, cache, host, kept;

class FakeApp extends ChangeNotifier implements AppController {
  @override
  bool backupOn = false;
  @override
  bool rangeChosen = false;
  @override
  DateTime? since;
  @override
  bool wifiOnly = true;
  @override
  ServerConfig? get server => null;
  @override
  final MediaStoreClient media = MediaStoreClient();

  final List<String> calls = <String>[];

  @override
  Future<void> setSince(DateTime? day) async =>
      calls.add('since ${day == null ? 'all' : 'from'}');
  @override
  Future<String?> setBackupOn(bool value) async {
    calls.add('backup $value');
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  void narrow(WidgetTester tester, {Size size = const Size(320, 640)}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  bool scrolls(WidgetTester tester) =>
      tester.widget<AlertDialog>(find.byType(AlertDialog)).scrollable;

  FakeKeep held(String id, {bool owned = true}) => FakeKeep()
    ..kept = [
      KeptView(
        album: KeptAlbum(id: id, name: id, folder: id, held: const {'x', 'y'}),
        total: 2,
        onPhone: 2,
      ),
    ];

  testWidgets('removing held items asks first', (tester) async {
    final keep = held('A');
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    await tester.tap(find.byKey(const ValueKey<String>('held-remove')));
    await tester.pumpAndSettle();
    expect(keep.calls, isEmpty);
    expect(find.textContaining('may be the only'), findsOneWidget);
    expect(scrolls(tester), isTrue);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(keep.calls, isEmpty);
    await tester.tap(find.byKey(const ValueKey<String>('held-remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('held-confirm')));
    await tester.pumpAndSettle();
    expect(keep.calls, ['approve A']);
  });

  for (final (id, words) in [
    (favouritesRule, 'no longer match this rule'),
    (monthsRule(3), 'no longer match this rule'),
    (personRule('p'), 'no longer match this rule'),
    ('A', 'left this album on your server'),
  ]) {
    testWidgets('held items of $id say why', (tester) async {
      await tester.pumpWidget(host(KeptPage(keep: held(id), cache: cache)));
      expect(find.textContaining('2 items $words'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('held-remove')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('left this album'),
        id == 'A' ? findsWidgets : findsNothing,
      );
    });
  }

  testWidgets('an album only unshared is not called gone from the server', (
    tester,
  ) async {
    final keep = FakeKeep()
      ..kept = [
        KeptView(
          album: const KeptAlbum(
            id: 'A',
            name: 'A',
            folder: 'A',
            owned: false,
            problem: AlbumProblem.gone,
          ),
        ),
      ];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    expect(find.textContaining('No longer shared with you'), findsOneWidget);
    expect(find.textContaining('No longer on your server'), findsNothing);
    expect(
      KeepController.albumMessage(const ApiException(ApiFailure.rejected)),
      contains('no longer shared with you'),
    );
  });

  testWidgets('Check now is not Resume', (tester) async {
    final keep = FakeKeep()..kept = [KeptView(album: kept('A'))];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    await tester.tap(find.byTooltip('Check now'));
    expect(keep.calls, ['check']);
  });

  testWidgets('turning backup on again offers what was chosen before', (
    tester,
  ) async {
    final app = FakeApp()..rangeChosen = true;
    await tester.pumpWidget(host(BackupPage(controller: app, cache: cache)));
    await tester.tap(find.byKey(const ValueKey<String>('backup-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('first-confirm')));
    await tester.pumpAndSettle();
    expect(app.calls, ['since all', 'backup true']);
  });

  testWidgets('turning backup on the first time offers new photos only', (
    tester,
  ) async {
    final app = FakeApp();
    await tester.pumpWidget(host(BackupPage(controller: app, cache: cache)));
    await tester.tap(find.byKey(const ValueKey<String>('backup-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('first-confirm')));
    await tester.pumpAndSettle();
    expect(app.calls, ['since from', 'backup true']);
  });

  testWidgets('a date chosen before is kept', (tester) async {
    final app = FakeApp()
      ..rangeChosen = true
      ..since = DateTime(2025, 3, 4);
    await tester.pumpWidget(host(BackupPage(controller: app, cache: cache)));
    await tester.tap(find.byKey(const ValueKey<String>('backup-switch')));
    await tester.pumpAndSettle();
    expect(find.text('Taken from Mar 4, 2025'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('first-confirm')));
    await tester.pumpAndSettle();
    expect(app.calls, ['backup true']);
  });

  testWidgets('signing out says the kept list is forgotten', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel(MediaStoreClient.channelName),
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel(MediaStoreClient.channelName),
        null,
      ),
    );
    final app = _SettingsApp();
    final keep = _SettingsKeep();
    await tester.pumpWidget(
      host(SettingsPage(controller: app, keep: keep, cache: cache)),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('sign-out')),
      200,
    );
    await tester.tap(find.byKey(const ValueKey<String>('sign-out')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('forgets which albums and rules you keep'),
      findsOneWidget,
    );
    expect(scrolls(tester), isTrue);
  });

  testWidgets('the Free Up Space advice names both folders on Android 10', (
    tester,
  ) async {
    final keep = FakeKeep()
      ..videosUnderMovies = true
      ..kept = [KeptView(album: kept('A'), total: 1, onPhone: 1)];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    expect(find.textContaining('Movies/Stillferry'), findsOneWidget);
    keep.videosUnderMovies = false;
    await tester.pumpWidget(
      host(KeptPage(key: UniqueKey(), keep: keep, cache: cache)),
    );
    expect(find.textContaining('Movies/Stillferry'), findsNothing);
  });

  testWidgets('storage limit choices are big enough to touch', (tester) async {
    await tester.pumpWidget(host(const Scaffold(body: CapDialog())));
    final options = find.byType(SimpleDialogOption);
    expect(options, findsWidgets);
    for (var i = 0; i < options.evaluate().length; i++) {
      expect(tester.getSize(options.at(i)).height, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('at twice the text size a notice keeps the width', (
    tester,
  ) async {
    narrow(tester);
    final keep = FakeKeep()
      ..stopped = true
      ..kept = [KeptView(album: kept('A'), total: 1, waiting: 1)];
    await tester.pumpWidget(
      host(KeptPage(keep: keep, cache: cache), textScale: 2),
    );
    final text = find.byKey(const ValueKey<String>('kept-notice'));
    expect(tester.getSize(text).width, greaterThan(240));
    await tester.pumpWidget(
      host(
        Scaffold(
          body: NoticeBar(
            text: 'Copies will lose their location.',
            onFix: () {},
          ),
        ),
        textScale: 2,
      ),
    );
    expect(
      tester.getSize(find.text('Copies will lose their location.')).width,
      greaterThan(240),
    );
  });

  testWidgets('the stop keeping question scrolls', (tester) async {
    narrow(tester, size: const Size(320, 320));
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => confirmStopKeeping(
              context,
              KeptView(album: kept('A'), frees: 100, onlyCopy: 1),
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(scrolls(tester), isTrue);
  });

  testWidgets('progress counting is not announced step by step', (
    tester,
  ) async {
    List<String> live() => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
          matching: find.byType(Text),
        ),
      ))
        text.data ?? '',
    ];
    final keep = FakeKeep()
      ..running = BacklogState.running
      ..kept = [KeptView(album: kept('A'), total: 9, waiting: 7)];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    expect(find.textContaining('7 items left'), findsOneWidget);
    expect(live().where((l) => l.contains(RegExp(r'\d'))), isEmpty);
    await tester.pumpWidget(
      host(KeptPage(key: UniqueKey(), keep: keep..paused = true, cache: cache)),
    );
    expect(live(), contains('Downloads are paused.'));
  });

  testWidgets('a swipe at the right edge away from the handle just scrolls', (
    tester,
  ) async {
    narrow(tester, size: const Size(400, 800));
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      host(
        Scaffold(
          body: TimelineView(
            groups: sampleGroups(30, 8),
            cache: cache,
            controller: controller,
          ),
        ),
      ),
    );
    await tester.dragFrom(const Offset(390, 500), const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    expect(controller.offset, lessThan(200));
  });

  test('the privacy page says what happens to thumbnails and removals', () {
    final page = File('docs/privacy.html').readAsStringSync();
    expect(page, isNot(contains('Large removals ask first')));
    expect(page, contains('without asking'));
    expect(page, contains('thumbnails from your server'));
    expect(page, contains('file picker keeps the thumbnails'));
  });
}

class _SettingsApp extends FakeApp {}

class _SettingsKeep extends FakeKeep {
  @override
  bool get chargingOnly => false;
  @override
  bool get attach => true;
}
