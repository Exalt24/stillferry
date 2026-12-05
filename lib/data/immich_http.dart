import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/upload_engine.dart';

/// Immich v3 over HTTP with an API key. The calls and fields follow the pinned OpenAPI file in
/// docs/vendor-contract/: POST /assets (multipart, `x-immich-checksum` header), POST
/// /assets/bulk-upload-check, POST /search/metadata and GET /server/about.
class ImmichHttpApi implements ImmichApi {
  ImmichHttpApi({
    required String baseUrl,
    required this.apiKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 60),
  }) : baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
       _client = client ?? http.Client();

  final String baseUrl;
  final String apiKey;
  final Duration timeout;
  final http.Client _client;

  Map<String, String> get headers => <String, String>{
    'x-api-key': apiKey,
    'Accept': 'application/json',
  };

  /// Maps a status code to what the queue should do about it.
  static ApiFailure failureFor(int status) {
    if (status == 401 || status == 403) return ApiFailure.auth;
    if (status == 408 || status == 429 || status >= 500) {
      return ApiFailure.server;
    }
    return ApiFailure.rejected;
  }

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(timeout);
    } on TimeoutException {
      throw const ApiException(ApiFailure.timeout, 'request timed out');
    } on SocketException catch (e) {
      throw ApiException(ApiFailure.network, e.message);
    } on http.ClientException catch (e) {
      throw ApiException(ApiFailure.network, e.message);
    }
  }

  void _expect(http.Response r, Set<int> ok) {
    if (!ok.contains(r.statusCode)) {
      throw ApiException(
        failureFor(r.statusCode),
        r.body.length > 200 ? r.body.substring(0, 200) : r.body,
        r.statusCode,
      );
    }
  }

  @override
  Future<List<CheckVerdict>> checkBulk(List<CheckRequest> requests) =>
      _guard(() async {
        final body = jsonEncode(<String, Object?>{
          'assets': <Map<String, Object?>>[
            for (final r in requests)
              <String, Object?>{'id': '${r.id}', 'checksum': r.checksum},
          ],
        });
        final r = await _client.post(
          Uri.parse('$baseUrl/api/assets/bulk-upload-check'),
          headers: <String, String>{
            ...headers,
            'Content-Type': 'application/json',
          },
          body: body,
        );
        _expect(r, <int>{200, 201});
        final results =
            (jsonDecode(r.body) as Map<String, Object?>)['results']!
                as List<Object?>;
        return <CheckVerdict>[
          for (final raw in results)
            CheckVerdict(
              id: int.parse((raw! as Map<String, Object?>)['id']! as String),
              accept: (raw as Map<String, Object?>)['action'] == 'accept',
              remoteId: raw['assetId'] as String?,
            ),
        ];
      });

  @override
  Future<UploadOutcome> upload(UploadRequest request) => _guard(() async {
    final req = http.MultipartRequest('POST', Uri.parse('$baseUrl/api/assets'))
      ..headers.addAll(headers)
      ..headers['x-immich-checksum'] = request.checksum
      ..fields['filename'] = request.name
      ..fields['fileCreatedAt'] = DateTime.fromMillisecondsSinceEpoch(
        request.takenMs,
        isUtc: true,
      ).toIso8601String()
      ..fields['fileModifiedAt'] = DateTime.fromMillisecondsSinceEpoch(
        request.modifiedMs,
        isUtc: true,
      ).toIso8601String();
    req.files.add(
      await http.MultipartFile.fromPath(
        'assetData',
        request.path,
        filename: request.name,
      ),
    );
    final streamed = await _client.send(req);
    final r = await http.Response.fromStream(streamed);
    _expect(r, <int>{200, 201});
    final json = jsonDecode(r.body) as Map<String, Object?>;
    return UploadOutcome(
      remoteId: json['id']! as String,
      duplicate: r.statusCode == 200 || json['status'] == 'duplicate',
    );
  });

  /// Converts the base64 checksum Immich returns for an asset to lower case hex.
  static String hexFromBase64(String b64) =>
      base64.decode(b64).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Every image on the server, paged through POST /search/metadata.
  Future<List<RemoteAsset>> listRemote({int pageSize = 1000}) =>
      _guard(() async {
        final out = <RemoteAsset>[];
        var page = 1;
        while (true) {
          final r = await _client.post(
            Uri.parse('$baseUrl/api/search/metadata'),
            headers: <String, String>{
              ...headers,
              'Content-Type': 'application/json',
            },
            body: jsonEncode(<String, Object?>{
              'page': page,
              'size': pageSize,
              'withExif': false,
            }),
          );
          _expect(r, <int>{200, 201});
          final assets =
              ((jsonDecode(r.body) as Map<String, Object?>)['assets']!
                  as Map<String, Object?>);
          for (final raw in assets['items']! as List<Object?>) {
            final m = raw! as Map<String, Object?>;
            out.add(
              RemoteAsset(
                remoteId: m['id']! as String,
                checksum: hexFromBase64(m['checksum']! as String),
                name: (m['originalFileName'] ?? '') as String,
                takenMs: DateTime.parse(
                  (m['fileCreatedAt'] ?? m['createdAt'])! as String,
                ).millisecondsSinceEpoch,
              ),
            );
          }
          if (assets['nextPage'] == null) break;
          page = int.parse('${assets['nextPage']}');
        }
        return out;
      });

  /// Server version string, used on the sign in screen to prove the key and address work.
  Future<String> serverVersion() => _guard(() async {
    final r = await _client.get(
      Uri.parse('$baseUrl/api/server/about'),
      headers: headers,
    );
    _expect(r, <int>{200});
    return (jsonDecode(r.body) as Map<String, Object?>)['version']! as String;
  });

  /// URL and headers for a remote thumbnail.
  Uri thumbnailUrl(String remoteId) =>
      Uri.parse('$baseUrl/api/assets/$remoteId/thumbnail?size=thumbnail');

  void close() => _client.close();
}
