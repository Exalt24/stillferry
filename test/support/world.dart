/// The real app on a stand-in phone and server: the SQLite file is real (through ffi), the media
/// channel, the long run's channel, WorkManager and the Immich server are stand-ins.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/background/backlog.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/data/app_db.dart';
import 'package:stillferry/data/keep_store.dart';
import 'package:stillferry/data/settings.dart';
import 'package:stillferry/keep_controller.dart';
import 'package:stillferry_media/stillferry_media.dart';
import 'package:workmanager_platform_interface/workmanager_platform_interface.dart';

/// Records what was asked of WorkManager.
class FakeWork extends WorkmanagerPlatform {
  final List<String> calls = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> cancelAll() async => calls.add('cancelAll');

  @override
  Future<void> cancelByUniqueName(String uniqueName) async =>
      calls.add('cancel $uniqueName');

  @override
  Future<void> registerOneOffTask(
    String uniqueName,
    String taskName, {
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    OutOfQuotaPolicy? outOfQuotaPolicy,
    ForegroundServiceConfig? foregroundServiceConfig,
    bool expedited = false,
  }) async => calls.add('once $uniqueName');

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async => calls.add('periodic $uniqueName');
}

/// The media channel as the Kotlin plugin answers it.
class FakePhoneChannel {
  String permission = 'granted';
  bool metered = false;
  bool charging = true;

  /// The notification's Stop, as it holds downloads and as it holds uploads.
  bool stopDownloads = false;
  bool stopUploads = false;
  String backlog = 'idle';
  bool lockTaken = false;
  bool videosUnderMovies = false;
  int free = 1 << 40;

  /// The right to read where photos were taken.
  bool location = true;

  /// The network in use is one the person uses their plain-HTTP server on.
  bool homeNetwork = true;

  /// What the plugin calls that network.
  String? network = 'home';

  /// Device photos as the media library lists them.
  final List<Map<String, Object?>> media = <Map<String, Object?>>[];
  final List<MethodCall> calls = <MethodCall>[];

  /// A method the plugin answers with an error.
  String? failOn;

  List<String> get names => [for (final c in calls) c.method];
  int get runsStarted => names.where((n) => n == 'startBacklog').length;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    if (call.method == failOn) throw PlatformException(code: 'media_error');
    final args = call.arguments;
    final uploads = args is Map && args['uploads'] == true;
    switch (call.method) {
      case 'permissionStatus' || 'requestPermission':
        return permission;
      case 'hasMediaLocation':
        return location;
      case 'page':
        final a = args as Map;
        return media
            .skip(a['offset'] as int)
            .take(a['limit'] as int)
            .toList(growable: false);
      case 'backlogState':
        return backlog;
      case 'startBacklog':
        return true;
      case 'stopBacklog':
        backlog = 'idle';
        return null;
      case 'stopPressed':
        return uploads ? stopUploads : stopDownloads;
      case 'clearStopPressed':
        if (uploads) {
          stopUploads = false;
        } else {
          stopDownloads = false;
        }
        return null;
      case 'isMetered':
        return metered;
      case 'keyMayTravel':
        return homeNetwork;
      case 'networkId':
        return network;
      case 'isCharging':
        return charging;
      case 'freeBytes':
        return free;
      case 'keptList':
        return <Map<String, Object?>>[];
      case 'acquireRunLock':
        return !lockTaken;
      case 'videosUnderMovies':
        return videosUnderMovies;
      default:
        return null;
    }
  }
}

/// An Immich server small enough to hold in a test.
class FakeImmich {
  late HttpServer _server;
  String get url => 'http://127.0.0.1:${_server.port}';

  /// Set to make every call fail with this status.
  int? status;
  String userId = 'u1';

  /// The key has no `user.read`.
  bool hidesUser = false;
  List<String> permissions = <String>['all'];

  /// Album id to its asset checksums (hex).
  final Map<String, List<String>> albums = <String, List<String>>{};
  final List<String> uploads = <String>[];

  /// The path of every call that reached the server.
  final List<String> seen = <String>[];

  static String _b64(String hex) => base64.encode([
    for (var i = 0; i + 1 < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);

  Map<String, Object?> _asset(String checksum) => <String, Object?>{
    'id': 'id-$checksum',
    'checksum': _b64(checksum),
    'originalFileName': '$checksum.jpg',
    'originalMimeType': 'image/jpeg',
    'type': 'IMAGE',
    'fileCreatedAt': '2026-01-01T00:00:00.000Z',
    'exifInfo': <String, Object?>{'fileSizeInByte': 100},
  };

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      final path = request.uri.path;
      seen.add(path);
      final body = await utf8.decoder.bind(request).join();
      Object? answer;
      if (path == '/api/server/about') {
        answer = {'version': 'v4.0.1'};
      } else if (path == '/api/api-keys/me') {
        answer = {'permissions': permissions};
      } else if (path == '/api/users/me') {
        answer = {'id': hidesUser ? null : userId};
      } else if (path == '/api/albums') {
        answer = [
          for (final e in albums.entries)
            {'id': e.key, 'albumName': e.key, 'assetCount': e.value.length},
        ];
      } else if (path.startsWith('/api/albums/')) {
        final id = path.split('/').last;
        answer = {'albumName': id, 'assetCount': albums[id]?.length ?? 0};
      } else if (path == '/api/search/metadata') {
        final wanted = (jsonDecode(body) as Map)['albumIds'] as List?;
        answer = {
          'assets': {
            'items': [
              if (wanted != null)
                for (final c in albums[wanted.single] ?? const <String>[])
                  _asset(c),
            ],
          },
        };
      } else if (path == '/api/assets') {
        uploads.add(path);
        answer = {'id': 'up-${uploads.length}', 'status': 'created'};
      } else if (path == '/api/assets/bulk-upload-check') {
        answer = {
          'results': [
            for (final a in (jsonDecode(body) as Map)['assets'] as List)
              {'id': (a as Map)['id'], 'action': 'accept'},
          ],
        };
      } else {
        answer = <String, Object?>{};
      }
      request.response
        ..statusCode = status ?? 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(answer));
      await request.response.close();
    });
  }

  Future<void> close() => _server.close(force: true);
}

class World {
  World._(this.dir);

  final Directory dir;
  final FakePhoneChannel phone = FakePhoneChannel();
  final FakeImmich server = FakeImmich();
  final FakeWork work = FakeWork();

  /// What the long run said when it ended.
  final List<({String title, String text})> notices =
      <({String title, String text})>[];
  late AppDb db;
  late AppSettings settings;
  final MediaStoreClient media = MediaStoreClient();
  final List<AppController> _apps = <AppController>[];
  final List<KeepController> _keeps = <KeepController>[];

  static const MethodChannel _mediaChannel = MethodChannel(
    MediaStoreClient.channelName,
  );

  static Future<World> create() async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final dir = await Directory.systemTemp.createTemp('stillferry');
    await databaseFactory.setDatabasesPath(dir.path);
    final w = World._(dir);
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_mediaChannel, w.phone.handle);
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.tekartik.sqflite'),
      (call) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => dir.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.exalt24.stillferry/backlog'),
      (call) async {
        if (call.method == 'finished') {
          final a = call.arguments as Map;
          w.notices.add((
            title: a['title'] as String,
            text: a['text'] as String,
          ));
        }
        return null;
      },
    );
    WorkmanagerPlatform.instance = w.work;
    await w.server.start();
    w.db = await AppDb.open(path: '${dir.path}/stillferry.db');
    w.settings = AppSettings(w.db);
    return w;
  }

  Future<void> close() async {
    for (final k in _keeps) {
      k.dispose();
    }
    for (final a in _apps) {
      a.dispose();
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await db.close();
    await server.close();
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Windows can still hold the database file for a moment.
    }
  }

  /// The settings as they are after a Connect.
  Future<void> signedIn({bool backup = false}) async {
    await settings.saveServer(
      ServerConfig(url: server.url, apiKey: 'k1'),
      userId: server.userId,
    );
    if (backup) await settings.setFlag(SettingKeys.backupOn, true);
  }

  AppController app() {
    final a = AppController(db: db, media: media);
    _apps.add(a);
    return a;
  }

  Future<KeepController> keep(AppController app) async {
    final k = KeepController(app);
    _keeps.add(k);
    await k.reload();
    return k;
  }

  /// A kept album with these files in this state.
  Future<void> keptAlbum(
    String id,
    List<String> checksums, {
    KeptState state = KeptState.done,
    Set<String> held = const <String>{},
  }) async {
    server.albums.putIfAbsent(id, () => [...checksums]);
    final store = SqliteKeepStore(db);
    await store.putAlbum(KeptAlbum(id: id, name: id, folder: id, held: held));
    await store.setMembers(id, [
      for (final c in checksums)
        AlbumAsset(
          id: 'id-$c',
          checksum: c,
          name: '$c.jpg',
          mime: 'image/jpeg',
          takenMs: 1767225600000,
          size: 100,
        ),
    ]);
    for (final c in checksums) {
      await store.putFile(
        KeptFile(
          checksum: c,
          assetId: 'id-$c',
          name: '$c.jpg',
          mime: 'image/jpeg',
          takenMs: 1767225600000,
          size: 100,
          folder: id,
          state: state,
        ),
      );
    }
  }

  /// A photo on the phone, listed by the media library and backed by a real file.
  Future<void> photo(int id, String content) async {
    final file = File('${dir.path}/DCIM/IMG_$id.jpg');
    await file.create(recursive: true);
    await file.writeAsString(content);
    phone.media.add(<String, Object?>{
      'id': id,
      'name': 'IMG_$id.jpg',
      'takenMs': 1767225600000 + id,
      'modifiedMs': 1767225600000,
      'size': content.length,
      'width': 1,
      'height': 1,
      'mime': 'image/jpeg',
      'path': file.path,
    });
  }

  /// Runs the long run to its last notification.
  Future<({String title, String text})> longRun() async {
    await backlogMain();
    return notices.last;
  }

  Future<List<RemoteAsset>> remote() => db.remoteAssets();
}
