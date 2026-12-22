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
