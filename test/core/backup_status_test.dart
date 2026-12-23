import 'package:flutter_test/flutter_test.dart';
import 'package:stillferry/core/backup_status.dart';

void main() {
  test('all safe is said only when connected, checked and nothing is left', () {
    const full = BackupFacts(
      files: 3,
      onServer: 3,
      connected: true,
      verified: true,
    );
    expect(statusFor(full).safe, isTrue);
    expect(statusFor(full).headline, 'All 3 files on your server');
    for (final f in const [
      BackupFacts(files: 3, onServer: 3, connected: true),
      BackupFacts(files: 3, onServer: 3, verified: true),
      BackupFacts(files: 3, onServer: 2, connected: true, verified: true),
      BackupFacts(
        files: 3,
        onServer: 3,
        connected: true,
        verified: true,
        unreachable: true,
      ),
      BackupFacts(
        files: 3,
        onServer: 3,
        connected: true,
        verified: true,
        keyRefused: true,
      ),
      BackupFacts(
        files: 3,
        onServer: 3,
        connected: true,
        verified: true,
        checking: 'x',
      ),
      BackupFacts(
        files: 3,
        onServer: 3,
        connected: true,
        verified: true,
        running: true,
      ),
      BackupFacts(files: 0, connected: true, verified: true),
    ]) {
      expect(statusFor(f).safe, isFalse);
    }
  });

  test('waiting for Wi-Fi is said only when something would be sent', () {
    const facts = BackupFacts(
      files: 3,
      onServer: 2,
      connected: true,
      verified: true,
      offWifi: true,
    );
    expect(statusFor(facts).headline, 'Waiting for Wi-Fi');
    const nothing = BackupFacts(
      files: 3,
      onServer: 2,
      connected: true,
      verified: true,
      offWifi: true,
      sendable: false,
    );
    expect(statusFor(nothing).headline, isNot('Waiting for Wi-Fi'));
  });

  test('one file is not called all 1 file', () {
    const one = BackupFacts(
      files: 1,
      onServer: 1,
      connected: true,
      verified: true,
    );
    expect(statusFor(one).headline, '1 file on your server');
  });

  test('each state offers the one thing to do', () {
    StatusAction action(BackupFacts f) => statusFor(f).action;
    expect(action(const BackupFacts(files: 1)), StatusAction.connect);
    expect(
      action(const BackupFacts(connected: true, keyRefused: true)),
      StatusAction.settings,
    );
    expect(
      action(const BackupFacts(connected: true, paused: true)),
      StatusAction.resume,
    );
    expect(
      action(const BackupFacts(connected: true, running: true)),
      StatusAction.stop,
    );
    expect(
      action(const BackupFacts(connected: true, waiting: true)),
      StatusAction.stop,
    );
    expect(
      action(const BackupFacts(connected: true, unreachable: true)),
      StatusAction.retry,
    );
    expect(
      action(const BackupFacts(connected: true, files: 2, onServer: 1)),
      StatusAction.backUp,
    );
    expect(
      statusFor(
        const BackupFacts(connected: true, waiting: true, wifiOnly: false),
      ).headline,
      'Waiting for a network',
    );
    expect(
      statusFor(const BackupFacts(connected: true, files: 2, failed: 1)).detail,
      '1 file could not be sent.',
    );
  });

  test('a reason is given for every queue state', () {
    String why({
      bool hashed = true,
      bool trashed = false,
      String? status,
      String? error,
    }) => reasonFor(
      hashed: hashed,
      trashed: trashed,
      queueStatus: status,
      lastError: error,
    );
    expect(why(hashed: false), 'Not checked yet');
    expect(why(trashed: true), 'In the trash on your server');
    expect(why(), 'Waiting to be sent');
    expect(why(status: 'inFlight'), 'Sending now');
    expect(why(status: 'done'), 'Deleted on the server, not sent again');
    expect(
      why(status: 'retryWait', error: 'ApiException(network : reset)'),
      'Will try again: no connection',
    );
    expect(
      why(status: 'failed', error: 'ApiException(rejected 413: big)'),
      'Gave up: too large for the server',
    );
    expect(
      why(
        status: 'failed',
        error: 'ApiException(rejected : cannot read file: x)',
      ),
      'Gave up: the file cannot be read',
    );
  });
}
