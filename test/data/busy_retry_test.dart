import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/data/busy_retry.dart';

class _Busy implements Exception {}

class _Other implements Exception {}

void main() {
  bool busy(Object e) => e is _Busy;

  test('a busy write is tried again until it goes through', () async {
    var calls = 0;
    final waits = <Duration>[];
    final result = await retryWhileBusy<int>(
      () async {
        calls++;
        if (calls < 3) throw _Busy();
        return 42;
      },
      isBusy: busy,
      sleep: (d) async => waits.add(d),
    );
    expect(result, 42);
    expect(calls, 3);
    expect(waits.length, 2);
    expect(waits[1], greaterThan(waits[0]), reason: 'the wait grows');
  });

  test(
    'it gives up after the last attempt and throws the busy error',
    () async {
      var calls = 0;
      await expectLater(
        retryWhileBusy<void>(
          () async {
            calls++;
            throw _Busy();
          },
          attempts: 4,
          isBusy: busy,
          sleep: (_) async {},
        ),
        throwsA(isA<_Busy>()),
      );
      expect(calls, 4);
    },
  );

  test('an error that is not a busy lock is thrown at once', () async {
    var calls = 0;
    await expectLater(
      retryWhileBusy<void>(
        () async {
          calls++;
          throw _Other();
        },
        isBusy: busy,
        sleep: (_) async {},
      ),
      throwsA(isA<_Other>()),
    );
    expect(calls, 1);
  });

  test('a plain exception is not mistaken for a busy lock', () {
    expect(isBusyError(Exception('database is locked')), isFalse);
  });
}
