import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:stillferry/app_controller.dart';
import 'package:stillferry/config.dart';
import 'package:stillferry/core/albums.dart';
import 'package:stillferry/core/keep_engine.dart';
import 'package:stillferry/core/library.dart';
import 'package:stillferry/data/app_db.dart';
import 'package:stillferry/data/settings.dart';
import 'package:stillferry_media/stillferry_media.dart';

/// Changing the server and signing out.
void main() {
  Album seen(String id, {bool owned = true}) =>
      Album(id: id, name: id, count: 1, owned: owned, shared: false);
  KeptAlbum keptRow(String id, {bool owned = true}) =>
      KeptAlbum(id: id, name: id, folder: id, owned: owned);

  test('the account id decides, and without it the albums have to match', () {
    bool same(
      String? before,
      String? now,
      List<KeptAlbum> kept, [
      List<Album> albums = const [],
    ]) => sameLibrary(
      oldUserId: before,
      newUserId: now,
      kept: kept,
      seen: albums,
    );
    expect(same('u1', 'u1', [keptRow('a')]), isTrue);
    expect(same('u1', 'u2', [keptRow('a')], [seen('a')]), isFalse);
    expect(same(null, 'u1', [keptRow('a')], [seen('a'), seen('b')]), isTrue);
    expect(same(null, null, [keptRow('a')], [seen('b')]), isFalse);
    // Another account that was only shared the same albums is not the same account.
    expect(
      same(null, null, [keptRow('a')], [seen('a', owned: false)]),
      isFalse,
    );
    expect(
      same(null, null, [keptRow('a', owned: false)], [seen('a', owned: false)]),
      isFalse,
    );
    expect(same(null, null, [keptRow(favouritesRule)], [seen('a')]), isFalse);
  });

  Map<String, String> signedIn() => <String, String>{
    SettingKeys.serverUrl: 'http://old',
    SettingKeys.apiKey: 'k1',
    SettingKeys.userId: 'u1',
    SettingKeys.certificate: 'ff',
    SettingKeys.lastRun: 'no route to old',
    SettingKeys.wifiOnly: '1',
  };

  test('a new address keeps the kept list unless told otherwise', () async {
    final db = _Db(signedIn());
    await AppSettings(db).saveServer(
      const ServerConfig(url: 'http://new', apiKey: 'k1'),
      userId: 'u1',
    );
    expect(db.forgot, ['server']);
    expect(db.values[SettingKeys.serverUrl], 'http://new');
    await AppSettings(db).saveServer(
      const ServerConfig(url: 'http://other', apiKey: 'k2'),
      keepKept: false,
    );
    expect(db.forgot, ['server', 'server', 'kept']);
    expect(db.values[SettingKeys.userId], isNull);
  });

  test('connecting to another account asks first and saves nothing', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    // The widget test below installs a binding that answers every request itself.
    HttpOverrides.global = null;
    server.listen((request) {
      final path = request.uri.path;
      final Object body = switch (path) {
        '/api/server/about' => {'version': 'v4.0.1'},
        '/api/api-keys/me' => {
          'permissions': ['all'],
        },
        '/api/users/me' => {'id': 'u2'},
        _ => {'assets': <String, Object?>{}},
      };
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      request.response.close();
    });
    final db = _Db(signedIn(), keptAlbum: true);
    final app = AppController(db: db, media: MediaStoreClient());
    final outcome = await app.connect(
      'http://127.0.0.1:${server.port}',
      'k9',
      allowUnencrypted: true,
    );
    expect(outcome.error, isNull);
    expect(outcome.otherLibrary, isTrue);
    expect(db.forgot, isEmpty);
    expect(db.values[SettingKeys.serverUrl], 'http://old');
  });

  testWidgets(
    'signing out takes the server with it, picker and downloads too',
    (tester) async {
      const channel = MethodChannel(MediaStoreClient.channelName);
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final db = _Db(signedIn());
      await tester.runAsync(() async {
        final parts = await Directory.systemTemp.createTemp('parts');
        File('${parts.path}/half.part').writeAsStringSync('x');
        await forgetSignIn(AppSettings(db), MediaStoreClient(), parts);
        expect(await parts.exists(), isFalse);
      });
      expect(calls, ['forgetAttached', 'rootsChanged']);
      expect(db.values.keys, [SettingKeys.wifiOnly]);
      expect(db.forgot, ['server', 'kept']);
    },
  );
}

/// The settings table and the one query the kept list needs.
class _Db implements AppDb {
  _Db(this.values, {bool keptAlbum = false}) : db = _Sql(keptAlbum);

  final Map<String, String> values;
  final List<String> forgot = <String>[];

  @override
  final Database db;

  @override
  Future<String?> setting(String key) async => values[key];
  @override
  Future<void> putSetting(String key, String value) async =>
      values[key] = value;
  @override
  Future<void> deleteSetting(String key) async => values.remove(key);
  @override
  Future<void> forgetKept() async => forgot.add('kept');
  @override
  Future<void> forgetServer({bool keepSent = false}) async =>
      forgot.add('server');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sql implements Database {
  _Sql(this.keptAlbum);

  final bool keptAlbum;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #query) return super.noSuchMethod(invocation);
    return Future<List<Map<String, Object?>>>.value([
      if (keptAlbum)
        {
          'id': 'a',
          'name': 'a',
          'folder': 'a',
          'owned': 1,
          'shared': 0,
          'added_ms': 0,
          'checked_ms': 0,
          'problem': 0,
          'held': '[]',
        },
    ]);
  }
}
