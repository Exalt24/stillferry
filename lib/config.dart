/// Build time switches. They exist so the measured before and after builds of docs/test-runs can be
/// rebuilt from the same source: the shipped defaults are the fixed behaviour.
class BuildConfig {
  /// `bounded` (default) or `naive`: the thumbnail cache of the first implementation.
  static const String cacheMode = String.fromEnvironment(
    'CACHE_MODE',
    defaultValue: 'bounded',
  );

  /// `io` (default) or `main`: the thread MediaStore listing runs on (the ANR drill).
  static const String mediaThread = String.fromEnvironment(
    'MEDIA_THREAD',
    defaultValue: 'io',
  );

  static bool get naiveCache => cacheMode == 'naive';

  static bool get mediaOnMainThread => mediaThread == 'main';
}

/// What the signed in app needs to talk to the server.
class ServerConfig {
  const ServerConfig({required this.url, required this.apiKey});

  final String url;
  final String apiKey;
}

class SettingKeys {
  static const String serverUrl = 'server_url';
  static const String apiKey = 'api_key';
  static const String wifiOnly = 'wifi_only';
  static const String paused = 'paused';
  static const String lastRun = 'last_run';
  static const String authFailed = 'auth_failed';
}
