import 'package:sqflite/sqflite.dart';

/// SQLite allows one writer at a time. The screen and the WorkManager job each hold a connection
/// to the same file, so a write can meet a lock the other side has not yet released and fail with
/// SQLITE_BUSY after the driver's own wait. Writes are short, so trying again a moment later is
/// the right answer, and anything that is not a busy error is thrown at once.
Future<T> retryWhileBusy<T>(
  Future<T> Function() operation, {
  int attempts = 6,
  Duration wait = const Duration(milliseconds: 750),
  Future<void> Function(Duration)? sleep,
  bool Function(Object error)? isBusy,
}) async {
  final busy = isBusy ?? isBusyError;
  final pause = sleep ?? (Duration d) => Future<void>.delayed(d);
  for (var attempt = 1; ; attempt++) {
    try {
      return await operation();
    } on Object catch (e) {
      if (attempt >= attempts || !busy(e)) rethrow;
      await pause(wait * attempt);
    }
  }
}

bool isBusyError(Object error) {
  if (error is! DatabaseException) return false;
  return error.getResultCode() == 5 ||
      error.toString().contains('database is locked');
}
