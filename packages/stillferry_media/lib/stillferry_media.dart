import 'package:flutter/services.dart';

/// One photo or video row as MediaStore reports it.
class MediaItem {
  const MediaItem({
    required this.id,
    required this.name,
    required this.takenMs,
    required this.modifiedMs,
    required this.size,
    required this.width,
    required this.height,
    required this.mime,
    required this.path,
  });

  factory MediaItem.fromMap(Map<Object?, Object?> m) => MediaItem(
    id: (m['id']! as num).toInt(),
    name: (m['name'] ?? '') as String,
    takenMs: (m['takenMs']! as num).toInt(),
    modifiedMs: (m['modifiedMs']! as num).toInt(),
    size: (m['size']! as num).toInt(),
    width: (m['width'] ?? 0) as int,
    height: (m['height'] ?? 0) as int,
    mime: (m['mime'] ?? '') as String,
    path: (m['path'] ?? '') as String,
  );

  final int id;
  final String name;
  final int takenMs;
  final int modifiedMs;
  final int size;
  final int width;
  final int height;
  final String mime;
  final String path;
}

/// One file the app wrote under `Pictures/Stillferry/<folder>/`.
class KeptMedia {
  const KeptMedia({
    required this.id,
    required this.name,
    required this.folder,
    required this.size,
    required this.modifiedMs,
    required this.path,
    this.trashed = false,
  });

  factory KeptMedia.fromMap(Map<Object?, Object?> m) => KeptMedia(
    id: (m['id']! as num).toInt(),
    name: (m['name'] ?? '') as String,
    folder: (m['folder'] ?? '') as String,
    size: (m['size']! as num).toInt(),
    modifiedMs: (m['modifiedMs']! as num).toInt(),
    path: (m['path'] ?? '') as String,
    trashed: m['trashed'] == true,
  );

  final int id;
  final String name;
  final String folder;
  final int size;
  final int modifiedMs;
  final String path;

  /// In the phone's trash. Only a question by id answers for such a file.
  final bool trashed;
}

/// [limited] is Android 14's "Select photos and videos": only the picked items are visible.
enum MediaPermission { granted, limited, denied, permanentlyDenied }

enum BacklogState { idle, waiting, running }

/// Dart side of the Kotlin plugin (one method channel).
class MediaStoreClient {
  MediaStoreClient({MethodChannel? channel, this.onMainThread = false})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'dev.exalt24.stillferry/media';

  final MethodChannel _channel;

  /// Reproduces the ANR drill: the Kotlin side runs the listing inside the channel handler.
  final bool onMainThread;

  static MediaPermission parsePermission(String? raw) {
    switch (raw) {
      case 'granted':
        return MediaPermission.granted;
      case 'limited':
        return MediaPermission.limited;
      case 'permanentlyDenied':
        return MediaPermission.permanentlyDenied;
      default:
        return MediaPermission.denied;
    }
  }

  Future<MediaPermission> permissionStatus() async =>
      parsePermission(await _channel.invokeMethod<String>('permissionStatus'));

  Future<MediaPermission> requestPermission() async =>
      parsePermission(await _channel.invokeMethod<String>('requestPermission'));

  /// False when Android hides GPS positions from the app.
  Future<bool> hasMediaLocation() async =>
      (await _channel.invokeMethod<bool>('hasMediaLocation')) ?? false;

  Future<void> openAppSettings() =>
      _channel.invokeMethod<void>('openAppSettings');

  /// False when no app on the phone can open the address.
  Future<bool> openUrl(String url) async =>
      (await _channel.invokeMethod<bool>('openUrl', <String, Object?>{
        'url': url,
      })) ??
      false;

  Future<int> count() async => (await _channel.invokeMethod<int>('count')) ?? 0;

  Future<List<MediaItem>> page(int offset, int limit) async {
    final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'page',
      <String, Object?>{
        'offset': offset,
        'limit': limit,
        'onMainThread': onMainThread,
      },
    );
    return <MediaItem>[
      for (final m in raw ?? const <Map<Object?, Object?>>[])
        MediaItem.fromMap(m),
    ];
  }

  Future<Uint8List> thumbnail(int id, int sizePx) async {
    final bytes = await _channel.invokeMethod<Uint8List>(
      'thumbnail',
      <String, Object?>{'id': id, 'size': sizePx},
    );
    if (bytes == null) {
      throw PlatformException(
        code: 'media_error',
        message: 'no thumbnail for $id',
      );
    }
    return bytes;
  }

  /// SHA-1 of a media file the app cannot open by its path, as on Android 10.
  Future<String?> sha1ByPath(String path) =>
      _channel.invokeMethod<String>('sha1', {'path': path});

  /// The files the app wrote under `Pictures/Stillferry/`, all of them or one folder's.
  Future<List<KeptMedia>> keptList([String? folder]) async {
    final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'keptList',
      <String, Object?>{'folder': folder},
    );
    return <KeptMedia>[
      for (final m in raw ?? const <Map<Object?, Object?>>[])
        KeptMedia.fromMap(m),
    ];
  }

  /// Null when the file is gone.
  Future<KeptMedia?> keptStat(int id) async {
    final raw = await _channel.invokeMapMethod<Object?, Object?>(
      'keptStat',
      <String, Object?>{'id': id},
    );
    return raw == null ? null : KeptMedia.fromMap(raw);
  }

  /// Copies a downloaded file into the phone's media library.
  Future<KeptMedia> keptPublish({
    required String source,
    required String folder,
    required String name,
    required String mime,
    required int takenMs,
  }) async {
    final raw = await _channel
        .invokeMapMethod<Object?, Object?>('keptPublish', <String, Object?>{
          'source': source,
          'folder': folder,
          'name': name,
          'mime': mime,
          'takenMs': takenMs,
        });
    return KeptMedia.fromMap(raw!);
  }

  /// False when the file is still there because Android would not let the app delete it.
  Future<bool> keptDelete(int id) async =>
      (await _channel.invokeMethod<bool>('keptDelete', <String, Object?>{
        'id': id,
      })) ??
      false;

  /// Moves a kept file to another folder. Null when Android would not.
  Future<KeptMedia?> keptMove(int id, String folder) async {
    final raw = await _channel.invokeMapMethod<Object?, Object?>(
      'keptMove',
      <String, Object?>{'id': id, 'folder': folder},
    );
    return raw == null ? null : KeptMedia.fromMap(raw);
  }

  /// The person pressed Stop on the notification and has not resumed since. The press holds downloads
  /// and [uploads] apart, so that resuming one does not resume the other.
  Future<bool> stopPressed({bool uploads = false}) async =>
      (await _channel.invokeMethod<bool>('stopPressed', <String, Object?>{
        'uploads': uploads,
      })) ??
      false;

  Future<void> clearStopPressed({bool uploads = false}) =>
      _channel.invokeMethod<void>('clearStopPressed', <String, Object?>{
        'uploads': uploads,
      });

  /// Android 10 files kept videos under Movies, not Pictures.
  Future<bool> videosUnderMovies() async =>
      (await _channel.invokeMethod<bool>('videosUnderMovies')) ?? false;

  /// The network in use is mobile data or another one Android counts as metered.
  Future<bool> isMetered() async =>
      (await _channel.invokeMethod<bool>('isMetered')) ?? false;

  /// Whether the key may be sent to [url] on the network in use. [trusted] are the networks the
  /// person called theirs; over https the answer is always yes.
  Future<bool> keyMayTravel(String url, List<String> trusted) async =>
      (await _channel.invokeMethod<bool>('keyMayTravel', <String, Object?>{
        'url': url,
        'trusted': trusted,
      })) ??
      false;

  /// What the network in use is called, or null when there is nothing to remember it by.
  Future<String?> networkId(String url) =>
      _channel.invokeMethod<String>('networkId', <String, Object?>{'url': url});

  /// One of the media library's pictures, turned the right way up and no larger than [maxPx].
  Future<Uint8List> photo(int id, int maxPx) async =>
      (await _channel.invokeMethod<Uint8List>('photo', <String, Object?>{
        'id': id,
        'size': maxPx,
      }))!;

  /// Offers one of the media library's files to another app. False when none could take it.
  Future<bool> share(int id, String mime) async =>
      (await _channel.invokeMethod<bool>('share', <String, Object?>{
        'id': id,
        'mime': mime,
      })) ??
      false;

  /// Opens one of the media library's files in another app. False when none can.
  Future<bool> openWith(int id, String mime) async =>
      (await _channel.invokeMethod<bool>('openWith', <String, Object?>{
        'id': id,
        'mime': mime,
      })) ??
      false;

  /// Drops the file picker's remembered album names and the files it fetched.
  Future<void> forgetAttached() =>
      _channel.invokeMethod<void>('forgetAttached');

  /// Tells the system file picker that what Stillferry offers it has changed.
  Future<void> rootsChanged() => _channel.invokeMethod<void>('rootsChanged');

  Future<bool> isCharging() async =>
      (await _channel.invokeMethod<bool>('isCharging')) ?? false;

  Future<int> freeBytes() async =>
      (await _channel.invokeMethod<int>('freeBytes')) ?? 0;

  /// One upload runner at a time. False while another one holds the lock.
  Future<bool> acquireRunLock(String owner) async =>
      (await _channel.invokeMethod<bool>('acquireRunLock', <String, Object?>{
        'owner': owner,
      })) ??
      false;

  Future<void> releaseRunLock(String owner) => _channel.invokeMethod<void>(
    'releaseRunLock',
    <String, Object?>{'owner': owner},
  );

  Future<void> requestNotifications() =>
      _channel.invokeMethod<void>('requestNotifications');

  /// Starts the run that keeps going with the app closed. Only works while the app is on screen.
  Future<bool> startBacklog({required bool wifiOnly}) async =>
      (await _channel.invokeMethod<bool>('startBacklog', <String, Object?>{
        'wifiOnly': wifiOnly,
      })) ??
      false;

  Future<void> stopBacklog() => _channel.invokeMethod<void>('stopBacklog');

  Future<BacklogState> backlogState() async {
    final raw = await _channel.invokeMethod<String>('backlogState');
    return BacklogState.values.asNameMap()[raw] ?? BacklogState.idle;
  }
}
