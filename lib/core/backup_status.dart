/// What the home screen says about the backup, worked out from plain facts so it can be tested.
library;

import 'since.dart';
import 'upload_engine.dart';

enum StatusAction { none, connect, settings, backUp, stop, resume, retry }

class BackupStatus {
  const BackupStatus(
    this.headline,
    this.detail, {
    this.action = StatusAction.none,
    this.safe = false,
    this.showList = false,
    this.busy = false,
  });

  final String headline;
  final String detail;
  final StatusAction action;

  /// Every file on the phone is on the server, by the server's own check.
  final bool safe;

  /// Offer the list of files that are not on the server.
  final bool showList;
  final bool busy;
}

class BackupFacts {
  const BackupFacts({
    this.sendable = true,
    this.files = 0,
    this.onServer = 0,
    this.failed = 0,
    this.connected = false,
    this.keyRefused = false,
    this.running = false,
    this.waiting = false,
    this.paused = false,
    this.stopped = false,
    this.wifiOnly = true,
    this.offWifi = false,
    this.away = false,
    this.checking,
    this.unreachable = false,
    this.verified = false,
    this.since,
    this.leftOut = 0,
  });

  /// The chosen start date in words, null when everything is backed up.
  final String? since;

  /// Older files the server does not have; [files] and [onServer] do not count them.
  final int leftOut;

  final int files;
  final int onServer;
  final int failed;
  final bool connected;
  final bool keyRefused;

  /// The backlog run is sending now.
  final bool running;

  /// The backlog run is queued until the network allows it.
  final bool waiting;
  final bool paused;

  /// Stop was pressed and not resumed.
  final bool stopped;
  final bool wifiOnly;

  /// "Wi-Fi only" is on and the network in use is metered.
  final bool offWifi;

  /// A plain HTTP server, and a network the person has not called theirs.
  final bool away;

  /// Progress text while files are being read and compared.
  final String? checking;
  final bool unreachable;

  /// A run would find something to send: not only files it never sends again.
  final bool sendable;

  /// The server has been asked since the app was opened.
  final bool verified;
}

String _files(int n) => n == 1 ? '1 file' : '$n files';

BackupStatus statusFor(BackupFacts f) {
  final left = f.files - f.onServer;
  // With a start date, no sentence speaks of the files without saying which ones.
  final from = f.since == null ? '' : ' since ${f.since}';
  final note = leftOutNote(f.leftOut);
  final showList = left > 0 || f.leftOut > 0;
  if (!f.connected) {
    return BackupStatus(
      'Not connected',
      'Connect your Immich server to back up ${_files(f.files)}$from.$note',
      action: StatusAction.connect,
    );
  }
  if (f.keyRefused) {
    return const BackupStatus(
      'The server refused your key',
      'Enter a new key to carry on.',
      action: StatusAction.settings,
    );
  }
  if (f.paused) {
    return BackupStatus(
      'Uploads are paused',
      '${f.onServer} of ${f.files}$from on your server.$note',
      action: StatusAction.resume,
      showList: showList,
    );
  }
  if (f.stopped && left > 0) {
    return BackupStatus(
      'Backup stopped',
      '${f.onServer} of ${f.files}$from on your server.$note',
      action: StatusAction.resume,
      showList: true,
    );
  }
  if (f.away) {
    return BackupStatus(
      'Waiting for your home network',
      'Last known: ${f.onServer} of ${f.files}$from on your server.$note',
      showList: showList,
    );
  }
  if (f.running) {
    return BackupStatus(
      'Backing up',
      '${f.onServer} of ${f.files}$from on your server. You can close the app.$note',
      action: StatusAction.stop,
      busy: true,
      showList: showList,
    );
  }
  // Said also with nothing queued: on Android 10 to 13 the long run ends at once on mobile data.
  if (f.waiting ||
      (f.offWifi && f.sendable && left > f.failed && f.checking == null)) {
    return BackupStatus(
      f.wifiOnly ? 'Waiting for Wi-Fi' : 'Waiting for a network',
      '${f.onServer} of ${f.files}$from on your server.$note',
      action: StatusAction.stop,
      showList: showList,
    );
  }
  if (f.checking != null) {
    return BackupStatus('Checking your files', f.checking!, busy: true);
  }
  if (f.unreachable) {
    return BackupStatus(
      'Server not reachable',
      'Last known: ${f.onServer} of ${f.files}$from on your server.$note',
      action: StatusAction.retry,
      showList: showList,
    );
  }
  if (left > 0) {
    return BackupStatus(
      '${_files(left)}$from not on your server',
      f.failed > 0
          ? '${_files(f.failed)} could not be sent.$note'
          : '${f.onServer} of ${f.files} backed up.$note',
      action: StatusAction.backUp,
      showList: true,
    );
  }
  if (f.files == 0) {
    return BackupStatus(
      'Nothing to back up$from',
      f.since == null
          ? 'There are no photos or videos on this phone.'
          : f.leftOut == 0
          ? 'No photos or videos on this phone are that new.'
          : note.trimLeft(),
      showList: showList,
    );
  }
  if (!f.verified) {
    return BackupStatus(
      '${_files(f.files)}$from backed up',
      'Not checked against the server yet.$note',
      action: StatusAction.retry,
      showList: showList,
    );
  }
  return BackupStatus(
    f.files == 1
        ? '1 file$from on your server'
        : 'All ${_files(f.files)}$from on your server',
    'Checked with your server.$note',
    // The "all safe" mark is for the whole phone: not while something is left out.
    safe: f.leftOut == 0,
    showList: showList,
  );
}

/// Why one file is not on the server, from its queue row.
String reasonFor({
  required bool hashed,
  required bool trashed,
  String? queueStatus,
  String? lastError,
  String? leftOutBefore,
}) {
  if (leftOutBefore != null) return 'Left out: taken before $leftOutBefore';
  if (!hashed) return 'Not checked yet';
  if (trashed) return 'In the trash on your server';
  switch (queueStatus) {
    case 'inFlight':
      return 'Sending now';
    case 'retryWait':
      return 'Will try again: ${plainError(lastError)}';
    case 'failed':
      return 'Gave up: ${plainError(lastError)}';
    case 'done':
      return 'Deleted on the server, not sent again';
    default:
      return 'Waiting to be sent';
  }
}

/// The stored error (`ApiException(kind status: message)`) in the person's words.
String plainError(String? error) {
  if (error == null) return 'unknown problem';
  if (error.contains('cannot read file')) return 'the file cannot be read';
  bool isKind(ApiFailure k) => error.startsWith('ApiException(${k.name}');
  if (isKind(ApiFailure.network)) return 'no connection';
  if (isKind(ApiFailure.timeout)) return 'the upload stalled';
  if (isKind(ApiFailure.server)) return 'the server had a problem';
  if (isKind(ApiFailure.certificate)) return 'the certificate is not trusted';
  if (error.contains(' 413')) return 'too large for the server';
  if (error.contains('unsupported')) return 'the server cannot take this type';
  return 'the server refused it';
}
