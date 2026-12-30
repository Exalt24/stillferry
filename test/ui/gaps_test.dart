// ignore_for_file: overridden_fields
import 'package:flutter/semantics.dart';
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
import 'package:stillferry/ui/albums_page.dart';
import 'package:stillferry/ui/backup_page.dart';
import 'package:stillferry/ui/connect_page.dart';
import 'package:stillferry/ui/kept_page.dart';
import 'package:stillferry/ui/settings_page.dart';
import 'package:stillferry/ui/viewer_page.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../support/fakes.dart';
import '../support/keep_fakes.dart';
import 'kept_test.dart' show FakeKeep, cache, host, kept;

const MethodChannel _channel = MethodChannel(MediaStoreClient.channelName);

/// The phone side of the method channel, with what was asked of it.
List<MethodCall> phone(
  WidgetTester tester,
  Object? Function(MethodCall call) answer,
) {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
    call,
  ) async {
    calls.add(call);
    return answer(call);
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      null,
    ),
  );
  return calls;
}

class ViewKeep extends FakeKeep {
  @override
  final MediaStoreClient media = MediaStoreClient();
  @override
  List<Album>? albums;
  @override
  String? albumsError;
  @override
  bool loadingAlbums = false;
  @override
  bool chargingOnly = false;
  @override
  bool attach = true;

  List<KeptItem> held = const <KeptItem>[];
  Object? detailFails;

  @override
  Future<void> loadAlbums() async {}
  @override
  KeptView? viewOf(String albumId) =>
      this.kept.where((v) => v.album.id == albumId).firstOrNull;
  @override
  Future<List<KeptItem>> items(String albumId) async => held;
  @override
  Future<AlbumDetail> detail(Album album) async =>
      throw const ApiException(ApiFailure.network, 'no');
}

class FakeApp extends ChangeNotifier implements AppController {
  @override
  final MediaStoreClient media = MediaStoreClient();
  @override
  ServerConfig? server;
  @override
  bool wifiOnly = true;
  @override
  bool backupOn = false;
  @override
  bool paused = false;
  @override
  Gate gate = Gate.loading;
  @override
  DateTime? since;
  @override
  bool rangeChosen = false;
  @override
  String? get sinceLabel => null;

  final List<String> calls = <String>[];
  DateTime? sinceSet;
  ConnectOutcome outcome = const ConnectOutcome(ok: true);
  @override
  String? savedUrl;

  @override
  Future<String?> setBackupOn(bool value) async {
    calls.add('backup $value');
    return null;
  }

  @override
  Future<void> setSince(DateTime? day) async {
    calls.add(day == null ? 'since all' : 'since day');
    sinceSet = day;
  }

  @override
  Future<ConnectOutcome> connect(
    String typed,
    String key, {
    bool allowUnencrypted = false,
    String? certificate,
    bool startOver = false,
  }) async {
    calls.add('connect $startOver');
    return startOver ? const ConnectOutcome(ok: true) : outcome;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

KeptView view(
  String id, {
  int total = 1,
  int onPhone = 0,
  int waiting = 0,
  AlbumProblem problem = AlbumProblem.none,
}) => KeptView(
  album: kept(id, problem: problem),
  total: total,
  onPhone: onPhone,
  waiting: waiting,
);

Album album(String name, {bool owned = true}) =>
    Album(id: name, name: name, count: 1, owned: owned, shared: false);

KeptItem video(KeptState? state, [int? id]) => KeptItem(
  const AlbumAsset(
    id: 'v',
    checksum: 'v',
    name: 'v.mp4',
    mime: 'video/mp4',
    takenMs: 0,
    size: 10,
  ),
  id,
  state,
);

void main() {
  testWidgets('a video of a kept album says why it is not here', (
    tester,
  ) async {
    final keep = ViewKeep()..kept = [view('A', waiting: 1)];
    String why(KeptState? state) => videoReason(keep, 'A', video(state));
    expect(why(KeptState.capped), contains('storage limit'));
    expect(why(KeptState.lost), contains('removed from this phone'));
    expect(why(KeptState.failed), contains('could not be downloaded'));
    expect(why(KeptState.elsewhere), contains('already has this video'));
    expect(why(KeptState.waiting), 'Not downloaded yet. 1 item waiting.');
    keep.offWifi = true;
    expect(why(KeptState.waiting), 'Not downloaded yet. Waiting for Wi-Fi.');
    keep
      ..offWifi = false
      ..charging = false;
    expect(
      why(KeptState.retry),
      'Not downloaded yet. Waiting for the charger.',
    );
    keep.kept = const <KeptView>[];
    expect(why(null), 'Keep this album to play its videos here.');

    keep
      ..kept = [view('A')]
      ..held = [video(KeptState.failed)];
    await tester.pumpWidget(
      host(ViewerPage(keep: keep, albumId: 'A', items: keep.held, start: 0)),
    );
    expect(find.textContaining('could not be downloaded'), findsOneWidget);
    expect(find.textContaining('Keep this album'), findsNothing);
    // The state changes while the page is open.
    keep.held = [video(KeptState.lost)];
    keep.notifyListeners();
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('removed from this phone'), findsOneWidget);
  });

  testWidgets('a kept album still coming in says what holds it up', (
    tester,
  ) async {
    final keep = ViewKeep()
      ..kept = [view('A', total: 4, onPhone: 1, waiting: 3)]
      ..paused = true;
    await tester.pumpWidget(
      host(AlbumPage(keep: keep, cache: cache, album: album('A'))),
    );
    await tester.pump();
    expect(find.text('Downloads are paused.'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    // It stands still at what has arrived instead of running for ever.
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.25);
    keep
      ..paused = false
      ..offWifi = true;
    keep.notifyListeners();
    await tester.pump();
    expect(find.text('Waiting for Wi-Fi.'), findsOneWidget);
  });

  testWidgets('Wi-Fi only is shown as covering downloads and backup, and the '
      'photo access row is read again on return', (tester) async {
    var access = 'denied';
    phone(tester, (c) => c.method == 'permissionStatus' ? access : null);
    await tester.pumpWidget(
      host(SettingsPage(controller: FakeApp(), keep: ViewKeep(), cache: cache)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Network'), findsOneWidget);
    expect(
      find.text('Downloads and backup do not use mobile data'),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('Wi-Fi only')).dy,
      lessThan(tester.getTopLeft(find.text('Downloads')).dy),
    );
    expect(find.text('Needs access to your photos'), findsOneWidget);
    access = 'granted';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Needs access to your photos'), findsNothing);
  });

  testWidgets('the seek bar is a slider at least 48 high', (tester) async {
    final semantics = tester.ensureSemantics();
    final sought = <Duration>[];
    await tester.pumpWidget(
      host(
        Material(
          child: SeekBar(
            position: const Duration(seconds: 30),
            duration: const Duration(seconds: 120),
            onSeek: (d) async => sought.add(d),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(Slider)).height,
      greaterThanOrEqualTo(48),
    );
    final data = tester.getSemantics(find.byType(Slider)).getSemanticsData();
    expect(data.flagsCollection.isSlider, isTrue);
    expect(data.hasAction(SemanticsAction.increase), isTrue);
    expect(data.value, '0:30 of 2:00');
    expect(data.label, contains('Position in the video'));
    await tester.tapAt(tester.getCenter(find.byType(Slider)));
    expect(sought.single.inSeconds, 60);
    semantics.dispose();
  });

  testWidgets('a file on the phone can be shared or opened elsewhere', (
    tester,
  ) async {
    var taken = true;
    final calls = phone(tester, (c) => c.method == 'photo' ? tinyPng : taken);
    final here = KeptItem(asset('p'), 7, KeptState.done);
    final keep = ViewKeep()
      ..kept = [view('A')]
      ..held = [here];
    await tester.pumpWidget(
      host(ViewerPage(keep: keep, albumId: 'A', items: [here], start: 0)),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Share'));
    await tester.tap(find.byTooltip('Open with'));
    await tester.pump();
    final sent = calls.where((c) => c.method != 'photo').toList();
    expect(sent.map((c) => c.method), ['share', 'openWith']);
    expect(sent.first.arguments, {'id': 7, 'mime': 'image/jpeg'});
    taken = false;
    await tester.tap(find.byTooltip('Share'));
    await tester.pump();
    expect(find.text('No app on this phone could take it.'), findsOneWidget);
  });

  testWidgets('a file that is not on the phone offers no sharing', (
    tester,
  ) async {
    final keep = ViewKeep();
    await tester.pumpWidget(
      host(
        ViewerPage(keep: keep, albumId: 'A', items: [video(null)], start: 0),
      ),
    );
    expect(find.byTooltip('Share'), findsNothing);
    expect(find.byTooltip('Open with'), findsNothing);
  });

  testWidgets('albums are found by name', (tester) async {
    final keep = ViewKeep()
      ..albums = [
        album('Holiday 2025'),
        album('Family'),
        album('Friends', owned: false),
      ];
    await tester.pumpWidget(host(AlbumsPage(keep: keep, cache: cache)));
    final box = find.byKey(const ValueKey<String>('album-search'));
    await tester.enterText(box, 'holi');
    await tester.pump();
    expect(find.text('Holiday 2025'), findsOneWidget);
    expect(find.text('Family'), findsNothing);
    await tester.enterText(box, 'zzz');
    await tester.pump();
    expect(find.text('No album name matches.'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.text('Family'), findsOneWidget);
  });

  testWidgets('with no answer from the server there are no dead tabs', (
    tester,
  ) async {
    final keep = ViewKeep()
      ..kept = [view('A')]
      ..albumsError = 'Your server is not reachable';
    await tester.pumpWidget(host(AlbumsPage(keep: keep, cache: cache)));
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('On this phone'), findsOneWidget);
    keep
      ..albumsError = null
      ..albums = [album('A')];
    keep.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsOneWidget);
  });

  testWidgets('a full phone is said to be full', (tester) async {
    final keep = ViewKeep()
      ..kept = [view('A', total: 3, waiting: 3)]
      ..noRoom = 2;
    expect(
      keptNotice(keep)?.text,
      'Not enough free space on this phone for 2 items. Free up some space.',
    );
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    expect(find.textContaining('Not enough free space'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(keep.calls, ['check']);
    // While smaller files are coming in, that is what it says.
    keep.running = BacklogState.running;
    expect(keptNotice(keep)?.text, contains('left to download'));
  });

  test('stop keeping never promises a copy the server may not have', () {
    KeptView v({
      int only = 0,
      AlbumProblem problem = AlbumProblem.none,
      bool owned = true,
      String id = 'A',
    }) => KeptView(
      album: KeptAlbum(
        id: id,
        name: id,
        folder: id,
        owned: owned,
        problem: problem,
      ),
      frees: 1000000,
      onlyCopy: only,
    );
    expect(stopKeepingText(v()), contains('Your server keeps them'));
    for (final text in [
      stopKeepingText(v(only: 3, problem: AlbumProblem.gone)),
      stopKeepingText(v(only: 3, problem: AlbumProblem.gone, owned: false)),
      stopKeepingText(v(only: 3)),
      stopKeepingText(v(only: 3, id: favouritesRule)),
      stopKeepingText(v(problem: AlbumProblem.unreachable)),
    ]) {
      expect(text, isNot(contains('server keeps')));
    }
    expect(stopKeepingText(v(only: 3)), contains('3 items'));
    expect(
      stopKeepingText(v(only: 3, problem: AlbumProblem.gone, owned: false)),
      contains('no longer shared with you'),
    );
  });

  test('the only copies are the files stopping would remove that the server '
      'dropped', () {
    final members = {
      'A': [asset('held'), asset('fine'), asset('shared')],
      'B': [asset('shared')],
    };
    final files = [
      for (final c in ['held', 'fine', 'shared'])
        KeptFile(
          checksum: c,
          assetId: 'id-$c',
          name: c,
          mime: 'image/jpeg',
          takenMs: 0,
          size: 10,
          folder: 'A',
          state: KeptState.done,
        ),
    ];
    final asked = keptViews(
      [
        kept('A', held: {'id-held', 'id-shared'}),
        kept('B'),
      ],
      members,
      files,
    );
    expect(asked.first.onlyCopy, 1);
    final gone = keptViews(
      [kept('A', problem: AlbumProblem.gone), kept('B')],
      members,
      files,
    );
    expect(gone.first.onlyCopy, 2);
  });

  testWidgets('turning backup on asks, and new photos only is the default', (
    tester,
  ) async {
    final app = FakeApp();
    await tester.pumpWidget(host(BackupPage(controller: app, cache: cache)));
    final flip = find.byKey(const ValueKey<String>('backup-switch'));
    await tester.tap(flip);
    await tester.pumpAndSettle();
    expect(find.text('New photos and videos only'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(app.calls, isEmpty);
    await tester.tap(flip);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('first-confirm')));
    await tester.pumpAndSettle();
    // The start date is in place before anything can be sent.
    expect(app.calls, ['since day', 'backup true']);
    expect(app.sinceSet!.day, DateTime.now().day);
    app.calls.clear();
    await tester.tap(flip);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('first-all')));
    await tester.tap(find.byKey(const ValueKey<String>('first-confirm')));
    await tester.pumpAndSettle();
    expect(app.calls, ['since all', 'backup true']);
  });

  testWidgets('the privacy policy opens before anything is connected', (
    tester,
  ) async {
    final calls = phone(
      tester,
      (call) => call.method == 'openUrl' ? true : null,
    );
    await tester.pumpWidget(
      host(ConnectPage(controller: FakeApp(), first: true)),
    );
    final link = find.byKey(const ValueKey<String>('privacy-link'));
    await tester.scrollUntilVisible(
      link,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(link);
    await tester.pump();
    final opened = calls.singleWhere((c) => c.method == 'openUrl');
    expect((opened.arguments as Map)['url'], endsWith('/privacy.html'));
  });

  testWidgets('another server or account is confirmed before the list goes', (
    tester,
  ) async {
    final app = FakeApp()..outcome = const ConnectOutcome(otherLibrary: true);
    await tester.pumpWidget(host(ConnectPage(controller: app, first: true)));
    final button = find.byKey(const ValueKey<String>('connect-button'));
    await tester.scrollUntilVisible(
      button,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Forget the kept list?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(app.calls, ['connect false']);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('forget-kept')));
    await tester.pumpAndSettle();
    expect(app.calls, ['connect false', 'connect false', 'connect true']);
  });
}
