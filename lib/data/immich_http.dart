import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../core/albums.dart';
import '../core/models.dart';
import '../core/upload_engine.dart';

typedef BodylessPost = Future<http.Response> Function(
  Uri url,
  Map<String, String> headers,
);

/// Sends through [_inner] and follows no redirect: a redirect carries the key to wherever it points.
class _NoRedirects extends http.BaseClient {
  _NoRedirects(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.followRedirects = false;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

/// Immich over HTTP with an API key. Files up to [resumableAbove] go in one POST /assets (multipart,
/// `x-immich-checksum` header). Larger ones go in pieces to /uploads, the resumable upload Immich v4
/// added, so a dropped connection costs one piece and not the whole file; a v3 server has no such
/// address and gets the single POST. The other calls are POST /assets/bulk-upload-check, POST
/// /search/metadata and GET /server/about.
class ImmichHttpApi implements ImmichApi {
  ImmichHttpApi({
    required String baseUrl,
    required this.apiKey,
    http.Client? client,
    String? certificateSha256,
    this.timeout = const Duration(seconds: 60),
    this.responseTimeout = const Duration(minutes: 5),
    this.resumableAbove = 16 * 1024 * 1024,
    this.chunkBytes = 8 * 1024 * 1024,
    BodylessPost? bodylessPost,
    this.permit,
  }) : _bodylessPost =
           bodylessPost ??
           ((url, headers) =>
               postSkippingInterim(url, headers, certificateSha256)),
       baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
       _client = _NoRedirects(client ?? clientTrusting(certificateSha256));

  final String baseUrl;
  final String apiKey;

  /// For the small calls, the whole call. For an upload, only the longest pause without progress: a
  /// large file on a slow line may take an hour and must not be cut off.
  final Duration timeout;

  /// How long to wait for the answer once the last byte has been handed to the socket.
  final Duration responseTimeout;
  final int resumableAbove;
  final int chunkBytes;
  final http.Client _client;
  final BodylessPost _bodylessPost;

  /// Asked before every call: whether the key may leave the phone on the network in use. Null always
  /// may, which is right for https.
  final Future<bool> Function()? permit;

  Future<void> _permitted() async {
    if (permit != null && !await permit!()) {
      throw const ApiException(
        ApiFailure.awayFromHome,
        'not your home network',
      );
    }
  }

  /// A client that also accepts the one self signed certificate the person confirmed.
  static http.Client clientTrusting(String? certificateSha256) {
    if (certificateSha256 == null) return http.Client();
    final inner = HttpClient()
      ..badCertificateCallback = (cert, host, port) =>
          fingerprint(cert.der) == certificateSha256;
    return IOClient(inner);
  }

  static String fingerprint(List<int> der) => sha256.convert(der).toString();

  Map<String, String> get headers => <String, String>{
    'x-api-key': apiKey,
    'Accept': 'application/json',
  };

  /// Maps a status code to what the queue should do about it.
  static ApiFailure failureFor(int status) {
    if (status == 401 || status == 403) return ApiFailure.auth;
    if (status >= 300 && status < 400) return ApiFailure.notImmich;
    if (status == 408 || status == 409 || status == 429 || status >= 500) {
      return ApiFailure.server;
    }
    return ApiFailure.rejected;
  }

  Future<T> _guardNetwork<T>(Future<T> Function() call) async {
    await _permitted();
    try {
      return await call();
    } on TimeoutException {
      throw const ApiException(ApiFailure.timeout, 'request timed out');
    } on http.RequestAbortedException {
      throw const ApiException(ApiFailure.timeout, 'no progress, given up');
    } on SocketException catch (e) {
      throw ApiException(ApiFailure.network, e.message);
    } on HandshakeException catch (e) {
      throw ApiException(ApiFailure.certificate, e.message);
    } on TlsException catch (e) {
      throw ApiException(ApiFailure.network, e.message);
    } on HttpException catch (e) {
      throw ApiException(ApiFailure.network, e.message);
    } on http.ClientException catch (e) {
      final m = e.message;
      throw ApiException(
        m.contains('CERTIFICATE') || m.contains('HandshakeException')
            ? ApiFailure.certificate
            : ApiFailure.network,
        m,
      );
    } on FileSystemException catch (e) {
      throw ApiException(ApiFailure.rejected, 'cannot read file: ${e.message}');
    }
  }

  Future<T> _guard<T>(Future<T> Function() call) =>
      _guardNetwork(() => call().timeout(timeout));

  void _expect(http.Response r, Set<int> ok) {
    if (!ok.contains(r.statusCode)) {
      final moved = r.statusCode >= 300 && r.statusCode < 400;
      throw ApiException(
        failureFor(r.statusCode),
        moved
            ? _originOf(r.headers['location'])
            : r.body.length > 200
            ? r.body.substring(0, 200)
            : r.body,
        r.statusCode,
      );
    }
  }

  /// The server a redirect names, or empty when it names none.
  static String _originOf(String? location) {
    final to = location == null ? null : Uri.tryParse(location);
    final web = to != null && (to.isScheme('http') || to.isScheme('https'));
    return web && to.host.isNotEmpty ? to.origin : '';
  }

  Map<String, Object?> _json(http.Response r) {
    try {
      return jsonDecode(r.body) as Map<String, Object?>;
    } on Object {
      throw ApiException(
        ApiFailure.notImmich,
        'the answer was not Immich',
        r.statusCode,
      );
    }
  }

  /// Asks about one made up file, so a key without `asset.upload` is refused at once. The list must
  /// not be empty: Immich 4.0.1 answers an empty one with a 500 (`checksum in ()`).
  Future<void> probeUpload() async {
    await checkBulk(const <CheckRequest>[
      CheckRequest(0, '0000000000000000000000000000000000000000'),
    ]);
  }

  @override
  Future<List<CheckVerdict>> checkBulk(List<CheckRequest> requests) async {
    if (requests.isEmpty) return const <CheckVerdict>[];
    return _guard(() async {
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
      final results = _json(r)['results']! as List<Object?>;
      return <CheckVerdict>[
        for (final raw in results)
          CheckVerdict(
            id: int.parse((raw! as Map<String, Object?>)['id']! as String),
            accept: (raw as Map<String, Object?>)['action'] == 'accept',
            remoteId: raw['assetId'] as String?,
            trashed: raw['isTrashed'] == true,
          ),
      ];
    });
  }

  /// Sends one request whose body is read from a stream. It is aborted when no piece has been taken
  /// for [timeout], and the wait for the answer afterwards is [responseTimeout].
  Future<http.Response> _sendBody({
    required String method,
    required Uri url,
    required Map<String, String> requestHeaders,
    required Stream<List<int>> body,
    required int length,
    void Function(int bytes)? onBytes,
    Future<void>? halt,
  }) async {
    final abort = Completer<void>();
    Timer? stall;
    void arm(Duration wait) {
      stall?.cancel();
      stall = Timer(wait, () {
        if (!abort.isCompleted) abort.complete();
      });
    }

    final request = http.AbortableStreamedRequest(
      method,
      url,
      abortTrigger: abort.future,
    )..contentLength = length;
    request.headers.addAll(requestHeaders);
    arm(timeout);
    var taken = 0;
    // Once the whole body is out, the answer is worth waiting for.
    unawaited(
      halt?.then((_) {
        if (!abort.isCompleted && taken < length) abort.complete();
      }),
    );
    // addStream follows the socket's pace, so a large file is never buffered whole in memory.
    final feeding = request.sink
        .addStream(
          body.map((piece) {
            taken += piece.length;
            onBytes?.call(taken);
            arm(taken >= length ? responseTimeout : timeout);
            return piece;
          }),
        )
        .whenComplete(request.sink.close);
    unawaited(feeding.catchError((Object _) {}));
    if (length == 0) arm(responseTimeout);
    try {
      final streamed = await _client.send(request);
      return await http.Response.fromStream(streamed).timeout(responseTimeout);
    } finally {
      stall?.cancel();
    }
  }

  @override
  Future<UploadOutcome> upload(
    UploadRequest request, {
    Future<void> Function(String? uploadUrl)? onUploadUrl,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  }) => _guardNetwork(() async {
    final file = File(request.path);
    final size = await file.length();
    if (size > resumableAbove) {
      final done = await _uploadInPieces(
        request,
        file,
        size,
        onUploadUrl,
        onProgress,
        halt,
      );
      if (done != null) return done;
    }
    return _uploadWhole(request, file, size, onProgress, halt);
  });

  Future<UploadOutcome> _uploadWhole(
    UploadRequest request,
    File file,
    int size,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  ) async {
    final form = http.MultipartRequest('POST', Uri.parse('$baseUrl/api/assets'))
      ..fields['filename'] = request.name
      ..fields['fileCreatedAt'] = _iso(request.takenMs)
      ..fields['fileModifiedAt'] = _iso(request.modifiedMs);
    form.files.add(
      http.MultipartFile(
        'assetData',
        file.openRead(),
        size,
        filename: request.name,
      ),
    );
    final length = form.contentLength;
    final body = form.finalize();
    final r = await _sendBody(
      method: 'POST',
      url: form.url,
      requestHeaders: <String, String>{
        ...headers,
        ...form.headers,
        'x-immich-checksum': request.checksum,
      },
      body: body,
      length: length,
      halt: halt,
      onBytes: onProgress == null
          ? null
          : (b) => onProgress(min(b, size), size),
    );
    _expect(r, <int>{200, 201});
    return _outcome(r);
  }

  /// Null when the server has no resumable upload (Immich v3 and older).
  Future<UploadOutcome?> _uploadInPieces(
    UploadRequest request,
    File file,
    int size,
    Future<void> Function(String? uploadUrl)? onUploadUrl,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  ) async {
    var url = request.uploadUrl;
    var offset = 0;
    if (url != null) {
      final status = await _client
          .get(Uri.parse('$baseUrl$url'), headers: headers)
          .timeout(timeout);
      if (status.statusCode == 404) {
        url = null;
      } else {
        _expect(status, <int>{200, 204});
        offset = int.tryParse(status.headers['upload-offset'] ?? '') ?? 0;
      }
    }
    if (url == null) {
      final created = await _bodylessPost(
        Uri.parse('$baseUrl/api/uploads'),
        <String, String>{
          ...headers,
          'x-immich-asset-data': assetData(
            request.name,
            request.takenMs,
            request.modifiedMs,
          ),
          'repr-digest': reprDigest(request.checksum),
          'upload-length': '$size',
          'upload-complete': '?0',
        },
      ).timeout(timeout);
      if (created.statusCode == 404) return null;
      if (created.statusCode == 200) return _outcome(created);
      _expect(created, <int>{201});
      url = created.headers['location'];
      if (url == null) return null;
      await onUploadUrl?.call(url);
      offset = 0;
    }
    var conflicts = 0;
    while (true) {
      final n = max(0, min(chunkBytes, size - offset));
      final last = offset + n >= size;
      final from = offset;
      final r = await _sendBody(
        method: 'PATCH',
        url: Uri.parse('$baseUrl$url'),
        requestHeaders: <String, String>{
          ...headers,
          'Content-Type': 'application/partial-upload',
          'upload-offset': '$offset',
          'upload-complete': last ? '?1' : '?0',
        },
        body: n == 0
            ? const Stream<List<int>>.empty()
            : file.openRead(offset, offset + n),
        length: n,
        halt: halt,
        onBytes: onProgress == null ? null : (b) => onProgress(from + b, size),
      );
      if (r.statusCode == 200) {
        await onUploadUrl?.call(null);
        return _outcome(r);
      }
      if (r.statusCode == 409 && ++conflicts < 3) {
        offset = int.tryParse(r.headers['upload-offset'] ?? '') ?? 0;
        continue;
      }
      if (r.statusCode == 404) {
        await onUploadUrl?.call(null);
        throw const ApiException(ApiFailure.server, 'the upload expired', 404);
      }
      if (r.statusCode != 204) {
        // The server drops an upload it calls inconsistent or wrong, so the next try starts over.
        if (r.statusCode == 400) await onUploadUrl?.call(null);
        _expect(r, const <int>{});
      }
      offset = int.tryParse(r.headers['upload-offset'] ?? '') ?? offset + n;
    }
  }

  UploadOutcome _outcome(http.Response r) {
    final json = _json(r);
    return UploadOutcome(
      remoteId: json['id']! as String,
      duplicate: json['status'] == 'duplicate',
    );
  }

  /// A POST with no body that reads past "1xx" answers. Immich sends `104 Upload Resumption Supported`
  /// before its real answer to POST /uploads, and `dart:io`'s HTTP client takes the 104 for the answer,
  /// so this one request is written on a plain socket.
  static Future<http.Response> postSkippingInterim(
    Uri url,
    Map<String, String> headers, [
    String? certificateSha256,
  ]) async {
    final Socket socket = url.scheme == 'https'
        ? await SecureSocket.connect(
            url.host,
            url.port,
            onBadCertificate: certificateSha256 == null
                ? null
                : (cert) => fingerprint(cert.der) == certificateSha256,
          )
        : await Socket.connect(url.host, url.port);
    try {
      final head = StringBuffer(
        'POST ${url.path}${url.hasQuery ? '?${url.query}' : ''} HTTP/1.1\r\n'
        'Host: ${url.authority}\r\nContent-Length: 0\r\nConnection: close\r\n',
      );
      headers.forEach((name, value) {
        if (value.contains('\r') || value.contains('\n')) {
          throw ApiException(ApiFailure.rejected, 'bad header $name');
        }
        head.write('$name: $value\r\n');
      });
      head.write('\r\n');
      socket.add(latin1.encode(head.toString()));
      await socket.flush();
      final bytes = <int>[];
      await for (final piece in socket) {
        bytes.addAll(piece);
        final done = parseResponse(bytes);
        if (done != null) return done;
      }
      final last = parseResponse(bytes, closed: true);
      if (last != null) return last;
      throw const ApiException(ApiFailure.network, 'connection closed early');
    } finally {
      socket.destroy();
    }
  }

  /// The first final (not 1xx) response in [bytes], or null while it is incomplete.
  static http.Response? parseResponse(List<int> bytes, {bool closed = false}) {
    var rest = latin1.decode(bytes);
    while (true) {
      final end = rest.indexOf('\r\n\r\n');
      if (end < 0) return null;
      final lines = rest.substring(0, end).split('\r\n');
      final status = int.tryParse(
        lines.first.split(' ').elementAtOrNull(1) ?? '',
      );
      if (status == null) {
        throw const ApiException(ApiFailure.notImmich, 'not an HTTP answer');
      }
      final body = rest.substring(end + 4);
      if (status < 200) {
        rest = body;
        continue;
      }
      final headers = <String, String>{
        for (final line in lines.skip(1))
          if (line.contains(':'))
            line.substring(0, line.indexOf(':')).toLowerCase(): line
                .substring(line.indexOf(':') + 1)
                .trim(),
      };
      // Node answers with a chunked body and no length. Waiting for the connection to close instead
      // hangs behind an https proxy that is slow to close it.
      final chunked = headers['transfer-encoding']?.toLowerCase() == 'chunked';
      final length = chunked
          ? null
          : int.tryParse(headers['content-length'] ?? '');
      final String? complete;
      if (chunked) {
        complete = _dechunk(body);
      } else if (length == null) {
        complete = closed ? body : null;
      } else {
        complete = body.length < length ? null : body.substring(0, length);
      }
      if (complete == null) return null;
      return http.Response.bytes(
        latin1.encode(complete),
        status,
        headers: headers,
      );
    }
  }

  /// The body of a chunked answer once its last (empty) chunk has arrived, else null.
  static String? _dechunk(String body) {
    final out = StringBuffer();
    var at = 0;
    while (true) {
      final line = body.indexOf('\r\n', at);
      if (line < 0) return null;
      final size = int.tryParse(
        body.substring(at, line).split(';').first.trim(),
        radix: 16,
      );
      if (size == null || size < 0) {
        throw const ApiException(ApiFailure.notImmich, 'not an HTTP answer');
      }
      if (size == 0) return out.toString();
      at = line + 2 + size + 2;
      if (at > body.length) return null;
      out.write(body.substring(line + 2, line + 2 + size));
    }
  }

  static String _iso(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

  /// RFC 9651 dictionary for `x-immich-asset-data`. A name outside printable ASCII is sent as a
  /// display string, percent encoded UTF-8.
  static String assetData(String name, int takenMs, int modifiedMs) =>
      'original-file-name=${structuredString(name)}, '
      'file-created-at="${_iso(takenMs)}", file-modified-at="${_iso(modifiedMs)}"';

  static String structuredString(String value) {
    final bytes = utf8.encode(value);
    if (bytes.every((b) => b >= 0x20 && b < 0x7f)) {
      return '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
    }
    final out = StringBuffer('%"');
    for (final b in bytes) {
      if (b >= 0x20 && b < 0x7f && b != 0x22 && b != 0x25) {
        out.writeCharCode(b);
      } else {
        out.write('%${b.toRadixString(16).padLeft(2, '0')}');
      }
    }
    out.write('"');
    return out.toString();
  }

  static String reprDigest(String hexSha1) {
    final bytes = <int>[
      for (var i = 0; i + 1 < hexSha1.length; i += 2)
        int.parse(hexSha1.substring(i, i + 2), radix: 16),
    ];
    return 'sha=:${base64.encode(bytes)}:';
  }

  /// Converts the base64 checksum Immich returns for an asset to lower case hex.
  static String hexFromBase64(String b64) =>
      base64.decode(b64).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Every photo and video on the server, paged through POST /search/metadata. Immich v4 pages with a
  /// cursor, older versions with a page number.
  Future<List<RemoteAsset>> listRemote({int pageSize = 1000}) async {
    final out = <RemoteAsset>[];
    Map<String, Object?> next = <String, Object?>{'page': 1};
    while (true) {
      final assets = await _guard(() async {
        final r = await _client.post(
          Uri.parse('$baseUrl/api/search/metadata'),
          headers: <String, String>{
            ...headers,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(<String, Object?>{
            ...next,
            'size': pageSize,
            'withExif': false,
          }),
        );
        _expect(r, <int>{200, 201});
        return _json(r)['assets']! as Map<String, Object?>;
      });
      for (final raw in assets['items']! as List<Object?>) {
        final m = raw! as Map<String, Object?>;
        out.add(
          RemoteAsset(
            remoteId: m['id']! as String,
            checksum: hexFromBase64(m['checksum']! as String),
            name: (m['originalFileName'] ?? '') as String,
            video: m['type'] == 'VIDEO',
            takenMs: DateTime.parse(
              (m['fileCreatedAt'] ?? m['createdAt'])! as String,
            ).millisecondsSinceEpoch,
          ),
        );
      }
      if (assets['nextCursor'] != null) {
        next = <String, Object?>{'cursor': assets['nextCursor']};
      } else if (assets['nextPage'] != null) {
        next = <String, Object?>{'page': int.parse('${assets['nextPage']}')};
      } else {
        return out;
      }
    }
  }

  /// One small search, so a key without `asset.read` is refused at once.
  Future<void> probeSearch() => _guard(() async {
    final r = await _client.post(
      Uri.parse('$baseUrl/api/search/metadata'),
      headers: <String, String>{...headers, 'Content-Type': 'application/json'},
      body: jsonEncode(<String, Object?>{'size': 1}),
    );
    _expect(r, <int>{200, 201});
  });

  /// Server version string, used on the sign in screen to prove the key and address work.
  Future<String> serverVersion() => _guard(() async {
    final r = await _client.get(
      Uri.parse('$baseUrl/api/server/about'),
      headers: headers,
    );
    if (r.statusCode == 404) {
      throw const ApiException(ApiFailure.notImmich, 'no Immich here', 404);
    }
    _expect(r, <int>{200});
    final version = _json(r)['version'];
    if (version is! String) {
      throw const ApiException(ApiFailure.notImmich, 'no version');
    }
    return version;
  });

  Future<Object?> _getJson(String path) => _guard(() async {
    final r = await _client.get(
      Uri.parse('$baseUrl/api$path'),
      headers: headers,
    );
    _expect(r, <int>{200});
    try {
      return jsonDecode(r.body) as Object?;
    } on FormatException {
      throw ApiException(
        ApiFailure.notImmich,
        'the answer was not Immich',
        r.statusCode,
      );
    }
  });

  /// What the key may do, in Immich's own names. `all` stands for every one.
  Future<Set<String>> permissions() async {
    final json = await _getJson('/api-keys/me');
    final list = json is Map<String, Object?> ? json['permissions'] : null;
    if (list is! List<Object?>) {
      throw const ApiException(ApiFailure.notImmich, 'no permission list');
    }
    return <String>{for (final p in list) '$p'};
  }

  /// The id of the account the key belongs to. Null for a key without `user.read`.
  Future<String?> userId() async {
    try {
      final json = await _getJson('/users/me');
      final id = json is Map<String, Object?> ? json['id'] : null;
      return id is String ? id : null;
    } on ApiException {
      return null;
    }
  }

  /// The person's own albums and the ones shared with them, by name.
  Future<List<Album>> albums() async {
    Future<List<Map<String, Object?>>> read(String query) async {
      final json = await _getJson('/albums$query');
      if (json is! List<Object?>) {
        throw const ApiException(ApiFailure.notImmich, 'no album list');
      }
      return json.cast<Map<String, Object?>>();
    }

    final own = <Object?>{for (final a in await read('?isOwned=true')) a['id']};
    final out = <Album>[
      for (final a in await read(''))
        Album(
          id: a['id']! as String,
          name: (a['albumName'] ?? '') as String,
          count: (a['assetCount'] ?? 0) as int,
          owned: own.contains(a['id']),
          shared: a['shared'] == true,
          coverId: a['albumThumbnailAssetId'] as String?,
        ),
    ];
    return out..sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0 ? byName : a.id.compareTo(b.id);
    });
  }

  /// The album's name, whether it is shared, and the server's own count of what is in it.
  Future<({String name, bool shared, int count})> album(String id) async {
    final json = await _getJson('/albums/$id');
    if (json is! Map<String, Object?> || json['assetCount'] is! int) {
      throw const ApiException(ApiFailure.notImmich, 'no album');
    }
    return (
      name: (json['albumName'] ?? '') as String,
      shared: json['shared'] == true,
      count: json['assetCount']! as int,
    );
  }

  /// The people with a name, in the server's order. Needs `person.read`.
  Future<List<Person>> people() async {
    final out = <Person>[];
    for (var page = 1; ; page++) {
      final json = await _getJson('/people?page=$page&size=500');
      if (json is! Map<String, Object?> || json['people'] is! List<Object?>) {
        throw const ApiException(ApiFailure.notImmich, 'no people list');
      }
      for (final raw in json['people']! as List<Object?>) {
        final m = raw! as Map<String, Object?>;
        final name = (m['name'] ?? '') as String;
        if (name.isNotEmpty) {
          out.add(Person(id: m['id']! as String, name: name));
        }
      }
      if (json['hasNextPage'] != true) return out;
    }
  }

  /// A person's name now. Throws [ApiFailure.rejected] when the server no longer knows them.
  Future<String> personName(String id) async {
    final json = await _getJson('/people/$id');
    if (json is! Map<String, Object?>) {
      throw const ApiException(ApiFailure.notImmich, 'no person');
    }
    return (json['name'] ?? '') as String;
  }

  /// A larger picture of a server file, for looking at one that is not on the phone.
  Uri previewUrl(String remoteId) =>
      Uri.parse('$baseUrl/api/assets/$remoteId/thumbnail?size=preview');

  /// Every photo and video of one album or keep rule, trashed ones left out. Any failed page throws, so a short
  /// list is never mistaken for an album that lost files.
  Future<List<AlbumAsset>> albumAssets(
    String albumId, {
    int pageSize = 1000,
    DateTime? now,
  }) async {
    final filter = searchFilter(albumId, now ?? DateTime.now());
    final out = <String, AlbumAsset>{};
    Map<String, Object?> next = <String, Object?>{'page': 1};
    while (true) {
      final assets = await _guard(() async {
        final r = await _client.post(
          Uri.parse('$baseUrl/api/search/metadata'),
          headers: <String, String>{
            ...headers,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(<String, Object?>{
            ...next,
            ...filter,
            'size': pageSize,
            'withExif': true,
          }),
        );
        _expect(r, <int>{200, 201});
        final found = _json(r)['assets'];
        if (found is! Map<String, Object?> ||
            found['items'] is! List<Object?>) {
          throw const ApiException(ApiFailure.notImmich, 'no asset list');
        }
        return found;
      });
      for (final raw in assets['items']! as List<Object?>) {
        final m = raw! as Map<String, Object?>;
        // The album's count leaves hidden items out (the video half of a motion photo), so they are
        // left out here too.
        if (m['isTrashed'] == true ||
            m['visibility'] == 'hidden' ||
            m['visibility'] == 'locked') {
          continue;
        }
        final exif = m['exifInfo'] as Map<String, Object?>?;
        final name = (m['originalFileName'] ?? '') as String;
        final id = m['id']! as String;
        out[id] = AlbumAsset(
          id: id,
          checksum: hexFromBase64(m['checksum']! as String),
          name: name,
          mime: mimeFor(
            name,
            m['originalMimeType'] as String?,
            video: m['type'] == 'VIDEO',
          ),
          takenMs: DateTime.parse(
            (m['fileCreatedAt'] ?? m['createdAt'])! as String,
          ).millisecondsSinceEpoch,
          size: ((exif?['fileSizeInByte'] ?? 0) as num).toInt(),
        );
      }
      if (assets['nextCursor'] != null) {
        next = <String, Object?>{'cursor': assets['nextCursor']};
      } else if (assets['nextPage'] != null) {
        next = <String, Object?>{'page': int.parse('${assets['nextPage']}')};
      } else {
        return out.values.toList();
      }
    }
  }

  /// Downloads the original into [target]. A part already there is continued with a Range request.
  /// The caller checks the checksum: only that says the file is whole and right.
  ///
  /// A failure to write (a full phone) is thrown as [FileSystemException], not as a server fault.
  Future<void> downloadOriginal(
    String assetId,
    File target, {
    int size = 0,
    void Function(int received)? onBytes,
    bool Function()? stopped,
  }) async {
    FileSystemException? local;
    final abort = Completer<void>();
    Timer? stall;
    void arm() {
      stall?.cancel();
      stall = Timer(timeout, () {
        if (!abort.isCompleted) abort.complete();
      });
    }

    try {
      await _guardNetwork(() async {
        var have = 0;
        try {
          if (await target.exists()) have = await target.length();
        } on FileSystemException catch (e) {
          local = e;
          return;
        }
        // All of it is there already. Immich answers a Range past the end with 404, which would read
        // as "the file is gone".
        if (size > 0 && have == size) return;
        if (size > 0 && have > size) have = 0;
        final request = http.AbortableRequest(
          'GET',
          Uri.parse('$baseUrl/api/assets/$assetId/original'),
          abortTrigger: abort.future,
        );
        request.headers.addAll(<String, String>{
          ...headers,
          'Accept': '*/*',
          if (have > 0) 'Range': 'bytes=$have-',
        });
        arm();
        final r = await _client.send(request);
        if (have > 0 && (r.statusCode == 404 || r.statusCode == 416)) {
          // The part no longer fits the file: start over next time.
          try {
            await target.delete();
          } on FileSystemException catch (e) {
            local = e;
          }
          throw ApiException(ApiFailure.server, 'bad part', r.statusCode);
        }
        if (r.statusCode != 200 && r.statusCode != 206) {
          throw ApiException(failureFor(r.statusCode), '', r.statusCode);
        }
        var received = r.statusCode == 206 ? have : 0;
        RandomAccessFile? out;
        try {
          try {
            out = await target.open(
              mode: received > 0 ? FileMode.append : FileMode.write,
            );
          } on FileSystemException catch (e) {
            local = e;
            return;
          }
          await for (final piece in r.stream) {
            arm();
            if (stopped?.call() ?? false) return;
            try {
              await out.writeFrom(piece);
            } on FileSystemException catch (e) {
              local = e;
              return;
            }
            received += piece.length;
            onBytes?.call(received);
          }
        } finally {
          try {
            await out?.close();
          } on FileSystemException catch (e) {
            local ??= e;
          }
        }
      });
    } finally {
      stall?.cancel();
    }
    final failed = local;
    if (failed != null) throw failed;
  }

  /// URL and headers for a remote thumbnail.
  Uri thumbnailUrl(String remoteId) =>
      Uri.parse('$baseUrl/api/assets/$remoteId/thumbnail?size=thumbnail');

  Future<http.Response> get(Uri url) async {
    await _permitted();
    return _client.get(url, headers: headers);
  }

  void close() => _client.close();
}
