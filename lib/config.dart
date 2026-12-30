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
  const ServerConfig({
    required this.url,
    required this.apiKey,
    this.certificateSha256,
  });

  final String url;
  final String apiKey;

  /// A self signed certificate the person confirmed for this server.
  final String? certificateSha256;
}

class SettingKeys {
  static const String serverUrl = 'server_url';
  static const String apiKey = 'api_key';
  static const String wifiOnly = 'wifi_only';
  static const String paused = 'paused';

  /// "Back up this phone". Absent means off.
  static const String backupOn = 'backup_on';
  static const String keepPaused = 'keep_paused';

  /// Stop on the backup card: uploads only, until Back up now or Resume.
  static const String backupStopped = 'backup_stopped';

  /// '1' once the person has chosen what to back up.
  static const String rangeChosen = 'range_chosen';
  static const String chargingOnly = 'charging_only';

  /// The most the kept files may take, in bytes. Absent means no limit.
  static const String storageCap = 'storage_cap';

  /// '1' while the server's albums are hidden from the system file picker.
  static const String attachOff = 'attach_off';
  static const String lastRun = 'last_run';
  static const String authFailed = 'auth_failed';

  /// The server's id for the account the key belongs to, when the key may read it.
  static const String userId = 'user_id';
  static const String certificate = 'cert_sha256';

  /// JSON list of the networks a plain HTTP server is used on.
  static const String homeNetworks = 'home_networks';
  static const String hashedWithLocation = 'hashed_with_location';

  /// `yyyy-mm-dd`: back up only what was taken on or after this day. Absent means everything.
  static const String since = 'since_day';
}
