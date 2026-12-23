import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/keep_controller.dart';
import 'package:stillferry/ui/album_page.dart';
import 'package:stillferry/ui/albums_page.dart';
import 'package:stillferry/ui/backup_page.dart';
import 'package:stillferry/ui/help_page.dart';
import 'package:stillferry/ui/kept_page.dart';
import 'package:stillferry/ui/settings_page.dart';
import 'package:stillferry/ui/timeline_view.dart';
import 'package:stillferry/ui/viewer_page.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../support/fakes.dart';
import '../support/keep_fakes.dart';
import 'kept_test.dart' show FakeKeep, cache, host, kept;
import 'review_ui_test.dart' show FakeApp;

class _App extends FakeApp {
  int settingsOpened = 0;

  @override
  Future<void> openSettings() async => settingsOpened++;
}

// The fields stand in for getters of the real controller.
// ignore_for_file: overridden_fields
class _Keep extends FakeKeep {
  @override
  bool get chargingOnly => false;
  @override
  bool get attach => true;
  @override
  final MediaStoreClient media = MediaStoreClient();

  @override
  List<Album>? albums = const <Album>[];
  @override
  String? albumsError;
  @override
  bool loadingAlbums = false;
  @override
  int loads = 0;
  @override
  Future<void> loadAlbums() async {
    loads++;
    notifyListeners();
  }

  List<Person> named = const <Person>[];
  @override
  Future<List<Person>> people() async => named;

  @override
  KeptView? viewOf(String albumId) =>
      this.kept.where((v) => v.album.id == albumId).firstOrNull;
  @override
  Future<List<KeptItem>> items(String albumId) async => [KeptItem(asset('x'))];
  @override
  Future<AlbumDetail> detail(Album album) async {
    final add = viewOf(album.id) == null ? 500 : 0;
    return AlbumDetail(
      assets: [asset('x')],
      size: 500,
      add: add,
      need: add,
      free: 1000000,
    );
  }

  void changed() => notifyListeners();
}

void main() {
  const channel = MethodChannel(MediaStoreClient.channelName);

  void media(WidgetTester tester, Future<Object?> Function(MethodCall) answer) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, answer);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  /// A finger moving in small steps, as a real one does.
  Future<void> swipe(WidgetTester tester) async {
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(PageView)) + const Offset(300, 0),
    );
    for (var i = 0; i < 60; i++) {
      await finger.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await finger.up();
  }

  Finder key(String value) => find.byKey(ValueKey<String>(value));

  Future<_App> settings(WidgetTester tester) async {
    final app = _App();
    await tester.pumpWidget(
      host(SettingsPage(controller: app, keep: _Keep(), cache: cache)),
    );
    await tester.pumpAndSettle();
    return app;
  }

  testWidgets('selected photos only does not read as on', (tester) async {
    final asked = <String>[];
    media(tester, (call) async {
      asked.add(call.method);
      return 'limited';
    });
    await settings(tester);
    expect(find.text('On'), findsNothing);
    expect(find.textContaining('Only the photos you picked'), findsOneWidget);
    await tester.tap(key('photo-access'));
    await tester.pumpAndSettle();
    expect(asked, contains('requestPermission'));
  });

  testWidgets('declining photo access does not open the phone settings', (
    tester,
  ) async {
    media(
      tester,
      (call) async =>
          call.method == 'requestPermission' ? 'permanentlyDenied' : 'denied',
    );
    final app = await settings(tester);
    await tester.tap(key('photo-access'));
    await tester.pumpAndSettle();
    expect(app.settingsOpened, 0);
  });

  testWidgets('access Android no longer asks about opens the phone settings', (
    tester,
  ) async {
    media(tester, (call) async => 'permanentlyDenied');
    final app = await settings(tester);
    await tester.tap(key('photo-access'));
    await tester.pumpAndSettle();
    expect(app.settingsOpened, 1);
  });

  testWidgets('photos that aged out of a date rule are not called lost', (
    tester,
  ) async {
    final keep = FakeKeep()
      ..kept = [
        KeptView(
          album: kept(monthsRule(1), held: {'x'}),
          total: 1,
          onPhone: 1,
          agedOut: true,
        ),
      ];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    await tester.tap(key('held-remove'));
    await tester.pumpAndSettle();
    expect(find.textContaining('only place left'), findsNothing);
    expect(find.textContaining('get older'), findsOneWidget);
  });

  testWidgets('a date rule that lost newer photos warns of the only copy', (
    tester,
  ) async {
    final keep = FakeKeep()
      ..kept = [
        KeptView(album: kept(monthsRule(1), held: {'x'}), total: 1, onPhone: 1),
      ];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    await tester.tap(key('held-remove'));
    await tester.pumpAndSettle();
    expect(find.textContaining('only place left'), findsOneWidget);
    expect(find.textContaining('get older'), findsNothing);
  });

  test(
    'age explains a removal only when every held item is older than the rule',
    () {
      final old = asset('old'), fresh = asset('fresh');
      final now = DateTime.fromMillisecondsSinceEpoch(
        old.takenMs,
        isUtc: true,
      ).add(const Duration(days: 400));
      final recent = AlbumAsset(
        id: fresh.id,
        checksum: fresh.checksum,
        name: fresh.name,
        mime: fresh.mime,
        takenMs: now.millisecondsSinceEpoch,
        size: fresh.size,
      );
      bool aged(Set<String> held) => keptViews(
        [kept(monthsRule(1), held: held)],
        {
          monthsRule(1): [old, recent],
        },
        const [],
        now: now,
      ).single.agedOut;
      expect(aged({old.id}), isTrue);
      expect(aged({old.id, recent.id}), isFalse);
      expect(aged(const {}), isFalse);
    },
  );

  testWidgets('new ones only names videos too', (tester) async {
    await tester.pumpWidget(host(const Scaffold(body: FirstBackupDialog())));
    expect(find.text('New photos and videos only'), findsOneWidget);
  });

  testWidgets('Check now says that it ran', (tester) async {
    final keep = FakeKeep()..kept = [KeptView(album: kept('A'))];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    await tester.tap(key('check-now'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SnackBar), findsOneWidget);
  });

  test('only a server that did not answer is called not reachable', () {
    expect(previewProblem(const PreviewRefused(500)), contains('500'));
    expect(
      previewProblem(const PreviewRefused(404)),
      isNot(contains('not reachable')),
    );
    expect(previewProblem(const PreviewRefused(401)), contains('your key'));
    expect(previewProblem(const FormatException()), contains('not reachable'));
  });

  testWidgets('a zoomed photo is panned, not swiped away', (tester) async {
    media(tester, (call) async => call.method == 'photo' ? tinyPng : null);
    final items = [KeptItem(asset('one'), 1), KeptItem(asset('two'), 2)];
    await tester.pumpWidget(
      host(ViewerPage(keep: _Keep(), albumId: 'A', items: items, start: 0)),
    );
    await tester.pumpAndSettle();
    final middle = tester.getCenter(find.byType(PageView));
    final up = await tester.startGesture(middle - const Offset(0, 30));
    final down = await tester.startGesture(middle + const Offset(0, 30));
    for (var i = 0; i < 6; i++) {
      await up.moveBy(const Offset(0, -20));
      await down.moveBy(const Offset(0, 20));
      await tester.pump();
    }
    await up.up();
    await down.up();
    await tester.pumpAndSettle();
    await swipe(tester);
    await tester.pumpAndSettle();
    expect(find.text('one.jpg'), findsOneWidget);
  });

  testWidgets('a photo that is not zoomed still swipes', (tester) async {
    media(tester, (call) async => call.method == 'photo' ? tinyPng : null);
    await tester.pumpWidget(
      host(
        ViewerPage(
          keep: _Keep(),
          albumId: 'A',
          items: [KeptItem(asset('one'), 1), KeptItem(asset('two'), 2)],
          start: 0,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await swipe(tester);
    await tester.pumpAndSettle();
    expect(find.text('two.jpg'), findsOneWidget);
  });

  testWidgets('Refresh reads the people again', (tester) async {
    final keep = _Keep();
    await tester.pumpWidget(host(AlbumsPage(keep: keep, cache: cache)));
    await tester.tap(find.text('Rules'));
    await tester.pumpAndSettle();
    keep.named = const [Person(id: 'p', name: 'Ana')];
    await tester.tap(key('albums-refresh'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Ana'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Ana'), findsOneWidget);
  });

  test('the help button hides the details it showed', () {
    expect(helpHtml, contains("classList.toggle('hidden')"));
    expect(helpHtml, contains("'Show details'"));
  });

  testWidgets('after stop keeping the page says what keeping adds', (
    tester,
  ) async {
    final keep = _Keep()
      ..kept = [KeptView(album: kept('A'), total: 1, onPhone: 1)];
    const album = Album(
      id: 'A',
      name: 'A',
      count: 1,
      owned: true,
      shared: false,
    );
    await tester.pumpWidget(
      host(AlbumPage(keep: keep, cache: cache, album: album)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    keep
      ..kept = const <KeptView>[]
      ..changed();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Adds 500 B'), findsOneWidget);
  });

  Future<ScrollController> timeline(WidgetTester tester) async {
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
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('a screen reader can name and move the scrubber', (tester) async {
    final semantics = tester.ensureSemantics();
    final controller = await timeline(tester);
    final node = tester.getSemantics(
      find.bySemanticsLabel('Timeline position'),
    );
    expect(node.value, 'Dec 1, 2026');
    void act(SemanticsAction action) => tester
        .binding
        .renderViews
        .single
        .owner!
        .semanticsOwner!
        .performAction(node.id, action);
    act(SemanticsAction.increase);
    await tester.pumpAndSettle();
    expect(node.value, 'Nov 30, 2026');
    act(SemanticsAction.decrease);
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    semantics.dispose();
  });

  testWidgets('a day is a heading with a count in items', (tester) async {
    final semantics = tester.ensureSemantics();
    await timeline(tester);
    expect(find.text('Dec 1, 2026   8 items'), findsOneWidget);
    expect(
      tester
          .getSemantics(find.text('Dec 1, 2026   8 items'))
          .flagsCollection
          .isHeader,
      isTrue,
    );
    semantics.dispose();
  });
}
