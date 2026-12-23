import 'package:workmanager/workmanager.dart';

import 'upload_job.dart';

const String syncTaskName = 'stillferry.sync';
const String syncUniqueName = 'stillferry-sync-now';
const String periodicUniqueName = 'stillferry-sync-periodic';

/// Entry point WorkManager starts in a background engine, also after the app process was killed.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      return await runUploadJob();
    } on Object {
      return false;
    }
  });
}

Future<void> initBackground() => Workmanager().initialize(callbackDispatcher);

Constraints _constraints({required bool wifiOnly}) => Constraints(
  networkType: wifiOnly ? NetworkType.unmetered : NetworkType.connected,
);

/// Queues one upload run now. `keep` leaves an already queued or running job alone, so pressing
/// the button twice never starts two runners.
Future<void> enqueueSyncNow({required bool wifiOnly}) =>
    Workmanager().registerOneOffTask(
      syncUniqueName,
      syncTaskName,
      constraints: _constraints(wifiOnly: wifiOnly),
      existingWorkPolicy: ExistingWorkPolicy.keep,
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(seconds: 10),
    );

/// The long run does not outlive a reboot, and this does: a job Android keeps, which finds the kept
/// work done, or finishes it, and retries while something is still waiting.
Future<void> enqueueResume({required bool wifiOnly}) =>
    Workmanager().registerOneOffTask(
      'stillferry-resume',
      syncTaskName,
      initialDelay: const Duration(minutes: 1),
      constraints: _constraints(wifiOnly: wifiOnly),
      existingWorkPolicy: ExistingWorkPolicy.replace,
      backoffPolicy: BackoffPolicy.linear,
      backoffPolicyDelay: const Duration(minutes: 1),
    );

/// Picks up new photos every 15 minutes (the WorkManager minimum), on an unmetered network by default.
/// The first run waits one period: a periodic job otherwise starts at once, next to the one queued by
/// [enqueueSyncNow], and the two runners upload the same photos (the server's checksum check keeps
/// that safe, but it doubles the traffic).
Future<void> schedulePeriodicSync({required bool wifiOnly}) =>
    Workmanager().registerPeriodicTask(
      periodicUniqueName,
      syncTaskName,
      frequency: const Duration(minutes: 15),
      initialDelay: const Duration(minutes: 15),
      constraints: _constraints(wifiOnly: wifiOnly),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(minutes: 1),
    );
