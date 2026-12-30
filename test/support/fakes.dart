import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:stillferry/core/day_grouping.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/core/upload_engine.dart';
import 'package:stillferry/ui/thumbnail_cache.dart';

class MemStore implements UploadStore {
  final Map<int, UploadItem> rows = <int, UploadItem>{};

  /// Every state a row has been written in, in order, so a test can judge transitions.
  final List<UploadItem> history = <UploadItem>[];

  @override
  Future<List<UploadItem>> items() async => rows.values.toList();

  @override
  Future<void> remove(int localId) async => rows.remove(localId);

  @override
  Future<void> put(UploadItem item) async {
    rows[item.localId] = item;
    history.add(item);
  }
}

class FakeClock {
  int now = 1000000;

  int call() => now;
}

/// Stands in for the process dying: the engine must not catch it.
class ProcessKilled implements Exception {
  const ProcessKilled();
}

class FakeServer {
  final Map<String, String> byChecksum = <String, String>{};
  int creates = 0;
  int uploadCalls = 0;

  /// Upload calls for a checksum the server already held.
  int duplicateUploads = 0;
  int _seq = 0;

  void preload(String checksum) => byChecksum[checksum] = 'pre-${_seq++}';
}

enum Fault {
  none,
  failBefore,
  failAfterStore,
  killBefore,
  killAfterStore,
  auth,
  serverError,
}

/// Seeded fault source: each call draws one outcome.
class FaultPlan {
  FaultPlan(this.rng, {this.pFault = 0.0, this.pKill = 0.0, this.pAuth = 0.0});

  final Random rng;
  double pFault;
  double pKill;
  double pAuth;

  Fault drawCheck() {
    final r = rng.nextDouble();
    if (r < pKill) return Fault.killBefore;
    if (r < pKill + pAuth) return Fault.auth;
    if (r < pKill + pAuth + pFault) {
      return rng.nextBool() ? Fault.failBefore : Fault.serverError;
    }
    return Fault.none;
  }

  Fault drawUpload() {
    final r = rng.nextDouble();
    if (r < pKill / 2) return Fault.killBefore;
    if (r < pKill) return Fault.killAfterStore;
    if (r < pKill + pAuth) return Fault.auth;
    if (r < pKill + pAuth + pFault) {
      return switch (rng.nextInt(3)) {
        0 => Fault.failBefore,
        1 => Fault.failAfterStore,
        _ => Fault.serverError,
      };
    }
    return Fault.none;
  }
}

/// A plan whose uploads always meet one fault (and whose checks never do).
class FixedPlan extends FaultPlan {
  FixedPlan(this.fixed) : super(Random(0));

  final Fault fixed;

  @override
  Fault drawCheck() => Fault.none;

  @override
  Fault drawUpload() => fixed;
}

class FakeApi implements ImmichApi {
  FakeApi(this.server, this.plan, {Set<String>? unsupported})
    : unsupported = unsupported ?? <String>{};

  final FakeServer server;
  final FaultPlan plan;

  /// Checksums the server refuses with a 4xx (an unsupported file).
  final Set<String> unsupported;

  @override
  Future<List<CheckVerdict>> checkBulk(List<CheckRequest> requests) async {
    switch (plan.drawCheck()) {
      case Fault.killBefore:
        throw const ProcessKilled();
      case Fault.auth:
        throw const ApiException(ApiFailure.auth, 'bad key', 401);
      case Fault.failBefore:
        throw const ApiException(ApiFailure.network, 'reset');
      case Fault.serverError:
        throw const ApiException(ApiFailure.server, 'boom', 503);
      default:
        break;
    }
    return <CheckVerdict>[
      for (final r in requests)
        server.byChecksum.containsKey(r.checksum)
            ? CheckVerdict(
                id: r.id,
                accept: false,
                remoteId: server.byChecksum[r.checksum],
              )
            : CheckVerdict(id: r.id, accept: true),
    ];
  }

  @override
  Future<UploadOutcome> upload(
    UploadRequest request, {
    Future<void> Function(String? uploadUrl)? onUploadUrl,
    void Function(int sent, int total)? onProgress,
    Future<void>? halt,
  }) async {
    server.uploadCalls++;
    final fault = plan.drawUpload();
    switch (fault) {
      case Fault.killBefore:
        throw const ProcessKilled();
      case Fault.auth:
        throw const ApiException(ApiFailure.auth, 'bad key', 401);
      case Fault.failBefore:
        throw const ApiException(ApiFailure.timeout, 'slow');
      case Fault.serverError:
        throw const ApiException(ApiFailure.server, 'boom', 500);
      default:
        break;
    }
    if (unsupported.contains(request.checksum)) {
      throw const ApiException(ApiFailure.rejected, 'unsupported', 415);
    }
    final had = server.byChecksum[request.checksum];
    if (had != null) server.duplicateUploads++;
    final id = had ?? 'srv-${server.byChecksum.length}-${request.checksum}';
    if (had == null) {
      server.byChecksum[request.checksum] = id;
      server.creates++;
    }
    if (fault == Fault.killAfterStore) throw const ProcessKilled();
    if (fault == Fault.failAfterStore) {
      throw const ApiException(ApiFailure.timeout, 'response lost');
    }
    return UploadOutcome(remoteId: id, duplicate: had != null);
  }
}

LocalAsset localAsset(int id, {String? checksum, int? takenMs, String? name}) =>
    LocalAsset(
      id: id,
      name: name ?? 'IMG_$id.jpg',
      takenMs: takenMs ?? 1700000000000 + id * 1000,
      modifiedMs: 1700000000000 + id * 1000,
      size: 1000 + id,
      width: 1600,
      height: 1200,
      mime: 'image/jpeg',
      path: '/sdcard/DCIM/IMG_$id.jpg',
      checksum: checksum,
    );

/// A valid 1 by 1 PNG, so tiles can decode something in widget tests.
final Uint8List tinyPng = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP438AAAAQBAYDFKhhdAAAAAElFTkSuQmCC',
);

class TinyPngSource implements ThumbnailSource {
  int loads = 0;

  @override
  Future<Uint8List> load(TimelineItem item, int px) async {
    loads++;
    return tinyPng;
  }
}

/// `days` calendar days of `perDay` photos each, newest first, in the viewer's own zone.
List<DayGroup> sampleGroups(
  int days,
  int perDay, {
  SyncState state = SyncState.localOnly,
}) {
  final items = <TimelineItem>[];
  for (var d = 0; d < days; d++) {
    for (var i = 0; i < perDay; i++) {
      final at = DateTime(
        2026,
        12,
        1,
      ).subtract(Duration(days: d)).add(Duration(hours: 8, minutes: i));
      items.add(
        TimelineItem(
          key: 'L${d * 1000 + i}',
          takenMs: at.millisecondsSinceEpoch,
          name: 'IMG_${d}_$i.jpg',
          state: state,
          localId: d * 1000 + i,
        ),
      );
    }
  }
  return groupByDay(items);
}
