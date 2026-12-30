import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/keep_controller.dart';
import 'package:stillferry/ui/album_page.dart';
import 'package:stillferry/ui/app.dart';
import 'package:stillferry/ui/kept_page.dart';
import 'package:stillferry/ui/thumbnail_cache.dart';
import 'package:stillferry_media/stillferry_media.dart';

import '../support/keep_fakes.dart';

/// What the Kept screen reads, without a database or a phone.
class FakeKeep extends ChangeNotifier implements KeepController {
  @override
  List<KeptView> kept = const <KeptView>[];
  @override
  int bytes = 0;
  @override
  BacklogState running = BacklogState.idle;
  @override
  bool paused = false;
  @override
  bool stopped = false;
  @override
  bool charging = true;
  @override
  bool keyRefused = false;
  @override
  bool offWifi = false;
  @override
  bool away = false;
  @override
  int? cap;
  @override
  int noRoom = 0;

  @override
  bool videosUnderMovies = false;

  final List<String> calls = <String>[];

  @override
  Future<String> checkNow() async {
    calls.add('check');
    return 'Checked with your server.';
  }

  @override
  Future<void> resumeDownloads() async => calls.add('resume');
  @override
  Future<void> approveRemoval(String albumId, [Set<String>? shown]) async =>
      calls.add('approve $albumId');
  @override
  Future<void> keepRemoved(String albumId) async => calls.add('keep $albumId');
  @override
  Future<void> downloadAgain(String albumId) async =>
      calls.add('again $albumId');
  @override
  Future<Released> remove(String albumId) async {
    calls.add('remove $albumId');
    return Released();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

KeptAlbum kept(
  String id, {
  AlbumProblem problem = AlbumProblem.none,
  Set<String> held = const <String>{},
}) => KeptAlbum(id: id, name: id, folder: id, problem: problem, held: held);

KeptFile file(String checksum, KeptState state, {int size = 100}) => KeptFile(
  checksum: checksum,
  assetId: checksum,
  name: checksum,
  mime: 'image/jpeg',
  takenMs: 0,
  size: size,
  folder: 'A',
  state: state,
);

Widget host(Widget child, {double textScale = 1}) => MaterialApp(
  theme: appTheme(Brightness.light),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
    child: child,
  ),
);

final ThumbnailCache cache = ThumbnailCache(
  source: DeviceAndServerThumbnails(media: MediaStoreClient()),
  options: CacheOptions.bounded,
);

void main() {
  test('removing an album frees only what no other kept album needs', () {
    final views = keptViews(
      [kept('A'), kept('B')],
      {
        'A': [asset('shared'), asset('mine'), asset('phone'), asset('gone')],
        'B': [asset('shared'), asset('later'), asset('bad')],
      },
      [
        file('shared', KeptState.done),
        file('mine', KeptState.done, size: 40),
        file('phone', KeptState.elsewhere),
        file('gone', KeptState.lost),
        file('bad', KeptState.failed),
      ],
    );
    final a = views.first;
    expect([a.total, a.onPhone, a.lost, a.bytes, a.frees], [4, 3, 1, 140, 40]);
    final b = views.last;
    expect([b.total, b.onPhone, b.waiting, b.failed, b.frees], [3, 1, 1, 1, 0]);
  });

  testWidgets('each thing holding downloads up has its sentence', (
    tester,
  ) async {
    final keep = FakeKeep()
      ..kept = [KeptView(album: kept('A'), total: 2, waiting: 2)];
    String? say() => keptNotice(keep)?.text;
    expect(say(), '2 items waiting.');
    keep.running = BacklogState.running;
    expect(say(), '2 items left to download. You can close the app.');
    keep.running = BacklogState.waiting;
    expect(say(), 'Waiting for the network.');
    keep.charging = false;
    expect(say(), 'Waiting for the charger.');
    keep.stopped = true;
    expect(say(), 'Downloads stopped.');
    keep.paused = true;
    expect(say(), 'Downloads are paused.');
    keep.keyRefused = true;
    expect(say(), 'The server refused your key.');
    keep
      ..keyRefused = false
      ..paused = false
      ..stopped = false
      ..charging = true
      ..offWifi = true;
    expect(say(), 'Waiting for Wi-Fi.');
    keep
      ..offWifi = false
      ..keyRefused = true;
    keep.kept = [KeptView(album: kept('A', problem: AlbumProblem.unreachable))];
    keep
      ..keyRefused = false
      ..paused = false;
    expect(say(), 'Server not reachable. Your kept files are still here.');
    keep.kept = [KeptView(album: kept('A'))];
    expect(say(), isNull);
  });

  testWidgets('a held removal offers both answers and a lost file a download', (
    tester,
  ) async {
    final keep = FakeKeep()
      ..bytes = 1500
      ..kept = [
        KeptView(
          album: kept('A', held: {'x', 'y'}),
          total: 3,
          onPhone: 2,
          lost: 1,
        ),
        KeptView(album: kept('B', problem: AlbumProblem.gone)),
      ];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    expect(find.text('1.5 KB used'), findsOneWidget);
    expect(
      find.text('2 items left this album on your server.'),
      findsOneWidget,
    );
    expect(find.textContaining('No longer on your server'), findsOneWidget);
    await tester.tap(find.text('Keep the files'));
    await tester.tap(find.text('Remove from phone'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('held-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Download again'));
    await tester.tap(find.byTooltip('Check now'));
    expect(keep.calls, ['keep A', 'approve A', 'again A', 'check']);
  });

  testWidgets('stop keeping asks first and states the space', (tester) async {
    final keep = FakeKeep()
      ..kept = [
        KeptView(album: kept('A'), total: 1, onPhone: 1, frees: 2000000),
      ];
    await tester.pumpWidget(host(KeptPage(keep: keep, cache: cache)));
    await tester.tap(find.byTooltip('Stop keeping'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2.0 MB is freed'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(keep.calls, isEmpty);
    await tester.tap(find.byTooltip('Stop keeping'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('remove-confirm')));
    await tester.pumpAndSettle();
    expect(keep.calls, ['remove A']);
  });

  testWidgets('nothing kept says what to do', (tester) async {
    await tester.pumpWidget(host(KeptPage(keep: FakeKeep(), cache: cache)));
    expect(find.textContaining('Nothing kept yet'), findsOneWidget);
  });

  testWidgets('it fits a narrow phone at twice the text size', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final keep = FakeKeep()
      ..stopped = true
      ..bytes = 95000000000
      ..kept = [
        KeptView(
          album: kept('A very long album name that goes on', held: {'x'}),
          total: 100000,
          waiting: 99999,
          lost: 1,
        ),
      ];
    await tester.pumpWidget(
      host(KeptPage(keep: keep, cache: cache), textScale: 2),
    );
    expect(tester.takeException(), isNull);
  });

  test('an album is one value the screens share', () {
    const album = Album(
      id: 'a',
      name: 'n',
      count: 0,
      owned: true,
      shared: false,
    );
    expect(album.coverId, isNull);
    expect(confirmStopKeeping, isNotNull);
  });
}
