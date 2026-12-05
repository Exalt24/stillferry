import '../config.dart';
import 'app_db.dart';

/// The few values the user sets: server address, API key, Wi-Fi only, pause.
class AppSettings {
  AppSettings(this._db);

  final AppDb _db;

  Future<ServerConfig?> server() async {
    final url = await _db.setting(SettingKeys.serverUrl);
    final key = await _db.setting(SettingKeys.apiKey);
    if (url == null || key == null || url.isEmpty || key.isEmpty) return null;
    return ServerConfig(url: url, apiKey: key);
  }

  Future<void> saveServer(ServerConfig c) async {
    await _db.putSetting(SettingKeys.serverUrl, c.url);
    await _db.putSetting(SettingKeys.apiKey, c.apiKey);
    await _db.deleteSetting(SettingKeys.authFailed);
  }

  Future<void> signOut() async {
    await _db.deleteSetting(SettingKeys.apiKey);
    await _db.deleteSetting(SettingKeys.authFailed);
  }

  Future<bool> flag(String key, {bool fallback = false}) async {
    final v = await _db.setting(key);
    return v == null ? fallback : v == '1';
  }

  Future<void> setFlag(String key, bool value) =>
      _db.putSetting(key, value ? '1' : '0');
}
