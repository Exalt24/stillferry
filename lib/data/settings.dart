import 'dart:convert';

import '../config.dart';
import '../core/since.dart';
import 'app_db.dart';

/// The few values the user sets: server address, API key, Wi-Fi only, pause.
class AppSettings {
  AppSettings(this._db);

  final AppDb _db;

  Future<ServerConfig?> server() async {
    final url = await _db.setting(SettingKeys.serverUrl);
    final key = await _db.setting(SettingKeys.apiKey);
    if (url == null || key == null || url.isEmpty || key.isEmpty) return null;
    return ServerConfig(
      url: url,
      apiKey: key,
      certificateSha256: await _db.setting(SettingKeys.certificate),
    );
  }

  /// Saves the server. Another address or key means what was known about the server is read again.
  /// The kept albums stay unless [keepKept] says they belong to another library. What was sent stays
  /// written down for the same account, so a photo deleted on the server is not sent again; without
  /// [sameAccount] only the same key or the same account id shows that.
  Future<void> saveServer(
    ServerConfig c, {
    bool keepKept = true,
    String? userId,
    bool? sameAccount,
  }) async {
    final url = await _db.setting(SettingKeys.serverUrl);
    final key = await _db.setting(SettingKeys.apiKey);
    final same =
        sameAccount ??
        (key == c.apiKey || (userId != null && userId == await this.userId()));
    if (url != null && (url != c.url || key != c.apiKey)) {
      await _db.forgetServer(keepSent: same);
    }
    // The networks were named for the old address.
    if (url != null && url != c.url) {
      await _db.deleteSetting(SettingKeys.homeNetworks);
    }
    if (!keepKept) await _db.forgetKept();
    if (userId != null) {
      await _db.putSetting(SettingKeys.userId, userId);
    } else if (!same) {
      await _db.deleteSetting(SettingKeys.userId);
    }
    final cert = c.certificateSha256;
    if (cert == null) {
      await _db.deleteSetting(SettingKeys.certificate);
    } else {
      await _db.putSetting(SettingKeys.certificate, cert);
    }
    await _db.putSetting(SettingKeys.serverUrl, c.url);
    await _db.putSetting(SettingKeys.apiKey, c.apiKey);
    await _db.deleteSetting(SettingKeys.authFailed);
  }

  Future<List<String>> homeNetworks() async {
    final raw = await _db.setting(SettingKeys.homeNetworks);
    return raw == null
        ? const <String>[]
        : (jsonDecode(raw) as List<Object?>).cast<String>();
  }

  /// The newest few are kept: a router changes what it hands out now and then.
  Future<void> addHomeNetwork(String id) async {
    final known = <String>[
      id,
      for (final n in await homeNetworks())
        if (n != id) n,
    ];
    await _db.putSetting(
      SettingKeys.homeNetworks,
      jsonEncode(known.take(8).toList()),
    );
  }

  Future<String?> serverUrl() => _db.setting(SettingKeys.serverUrl);

  Future<String?> apiKey() => _db.setting(SettingKeys.apiKey);

  Future<String?> userId() => _db.setting(SettingKeys.userId);

  Future<void> signOut() async {
    await _db.forgetServer();
    await _db.forgetKept();
    for (final key in const <String>[
      SettingKeys.serverUrl,
      SettingKeys.apiKey,
      SettingKeys.certificate,
      SettingKeys.homeNetworks,
      SettingKeys.userId,
      SettingKeys.authFailed,
      // Turning backup on again asks what to send, to whichever server comes next.
      SettingKeys.backupOn,
      SettingKeys.backupStopped,
      // The last run's words can hold an error that names the server.
      SettingKeys.lastRun,
    ]) {
      await _db.deleteSetting(key);
    }
  }

  /// The day to back up from, or null for everything. Signing out keeps it: it is about the phone.
  Future<DateTime?> since() async =>
      parseSinceDay(await _db.setting(SettingKeys.since));

  Future<void> setSince(DateTime? day) => day == null
      ? _db.deleteSetting(SettingKeys.since)
      : _db.putSetting(SettingKeys.since, formatSinceDay(day));

  Future<int> cutoffMs() async => cutoffMsOf(await since());

  Future<int?> storageCap() async =>
      int.tryParse(await _db.setting(SettingKeys.storageCap) ?? '');

  Future<void> setStorageCap(int? bytes) => bytes == null
      ? _db.deleteSetting(SettingKeys.storageCap)
      : _db.putSetting(SettingKeys.storageCap, '$bytes');

  Future<bool> flag(String key, {bool fallback = false}) async {
    final v = await _db.setting(key);
    return v == null ? fallback : v == '1';
  }

  Future<void> setFlag(String key, bool value) =>
      _db.putSetting(key, value ? '1' : '0');
}
