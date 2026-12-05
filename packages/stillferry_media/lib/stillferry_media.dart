import 'package:flutter/services.dart';

/// One photo row as MediaStore reports it.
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

enum MediaPermission { granted, denied, permanentlyDenied }

/// Dart side of the Kotlin MediaStore plugin (one method channel).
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

  Future<void> openAppSettings() =>
      _channel.invokeMethod<void>('openAppSettings');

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
}
