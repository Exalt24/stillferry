import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/models.dart';
import 'package:stillferry/ui/thumbnail_cache.dart';

class FakeSource implements ThumbnailSource {
  final List<String> started = <String>[];
  final Map<String, Completer<Uint8List>> pending =
      <String, Completer<Uint8List>>{};
  int bytesEach = 100;
  bool manual = false;

  @override
  Future<Uint8List> load(TimelineItem item, int px) {
    started.add('${item.key}@$px');
    if (!manual) return Future<Uint8List>.value(Uint8List(bytesEach));
    return (pending['${item.key}@$px'] = Completer<Uint8List>()).future;
  }

  void finish(String key) => pending[key]!.complete(Uint8List(bytesEach));
}

TimelineItem t(int i) => TimelineItem(
  key: 'L$i',
  takenMs: i,
  name: 'n$i',
  state: SyncState.localOnly,
  localId: i,
);

const bounded = CacheOptions(
  maxBytes: 350,
  maxConcurrent: 2,
  requestPx: 0,
  cancelQueued: true,
  newestFirst: true,
  decodeAtTileSize: true,
);

void main() {
  test('holds no more bytes than its budget and drops the least recently used first', () async {
    final src = FakeSource();
    final c = ThumbnailCache(source: src, options: bounded);
    for (var i = 1; i <= 3; i++) {
      await c.request(t(i), 64).future;
    }
    expect(c.heldBytes, 300);
    await c.request(t(1), 64).future; // touch 1: now 2 is the oldest
    await c.request(t(4), 64).future;
    expect(c.heldBytes <= 350, isTrue);
    expect(c.peek(t(2), 64), isNull, reason: '2 was least recently used');
    expect(c.peek(t(1), 64), isNotNull);
    expect(c.peek(t(4), 64), isNotNull);
    expect(c.peakHeldBytes <= 400, isTrue);
  });

  test(
    'a repeat request is served from memory without asking the source again',
    () async {
      final src = FakeSource();
      final c = ThumbnailCache(source: src, options: bounded);
      await c.request(t(1), 64).future;
      await c.request(t(1), 64).future;
      expect(src.started.length, 1);
    },
  );

  test('the request size follows the tile unless a fixed size is set', () {
    final src = FakeSource();
    expect(ThumbnailCache(source: src, options: bounded).pxFor(270), 270);
    expect(
      ThumbnailCache(source: src, options: CacheOptions.naive).pxFor(270),
      512,
    );
  });

  test('limits concurrent loads, loads the newest queued request first, and drops cancelled queued ones', () async {
    final src = FakeSource()..manual = true;
    final c = ThumbnailCache(source: src, options: bounded);
    final tickets = <int, ThumbnailTicket>{
      for (var i = 1; i <= 5; i++) i: c.request(t(i), 64),
    };
    expect(src.started, [
      'L1@64',
      'L2@64',
    ], reason: 'two at a time, the rest wait');
    tickets[4]!.cancel(); // scrolled away while queued
    src.finish('L1@64');
    await tickets[1]!.future;
    await Future<void>.delayed(Duration.zero);
    expect(src.started, [
      'L1@64',
      'L2@64',
      'L5@64',
    ], reason: 'the newest queued request goes next');
    src.finish('L2@64');
    await tickets[2]!.future;
    await Future<void>.delayed(Duration.zero);
    expect(src.started, [
      'L1@64',
      'L2@64',
      'L5@64',
      'L3@64',
    ], reason: 'L4 was cancelled and never loaded');
    expect(await tickets[4]!.future, isNull);
  });

  test('the naive preset never evicts', () async {
    final src = FakeSource()..bytesEach = 1000;
    final c = ThumbnailCache(source: src, options: CacheOptions.naive);
    for (var i = 0; i < 50; i++) {
      await c.request(t(i), 64).future;
    }
    expect(c.entries, 50);
    expect(c.heldBytes, 50000);
  });

  test('a failing load completes the ticket with nothing and lets the next one run', () async {
    final src = _Failing();
    final c = ThumbnailCache(source: src, options: bounded);
    expect(await c.request(t(1), 64).future, isNull);
    expect(await c.request(t(2), 64).future, isNotNull);
  });
}

class _Failing implements ThumbnailSource {
  @override
  Future<Uint8List> load(TimelineItem item, int px) async {
    if (item.localId == 1) throw StateError('gone');
    return Uint8List(10);
  }
}
