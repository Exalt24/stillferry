package dev.exalt24.stillferry_media

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * "Back up everything now": one long run that keeps going with the app closed and the screen off.
 *
 * Android 14 and newer get a user-initiated data transfer job, which has no 10 minute limit and no daily
 * cap. Android 10 to 13 get a data sync foreground service. Both start a second Flutter engine that runs
 * `backlogMain` from `lib/background/backlog.dart`, so the queue code is the same as on screen.
 */
object Backlog {
    const val TAG = "StillferryBacklog"
    private const val JOB_ID = 4212
    const val NOTIFICATION_ID = 4213
    const val DONE_NOTIFICATION_ID = 4214
    private const val CHANNEL_ID = "backup"

    /** Whether the run is fetching or sending, and what its notification says. Set by the Dart side. */
    private var downloading = true
    /** Set by the notification's Stop, read by the run before it takes more work: downloads, uploads. */
    const val STOP_KEY = "stop_pressed"
    const val STOP_UPLOADS_KEY = "stop_uploads_pressed"

    private var engine: FlutterEngine? = null
    private var onFinished: (() -> Unit)? = null
    private var startedAt = System.currentTimeMillis()

    val running: Boolean get() = engine != null

    fun scheduled(context: Context): Boolean {
        if (running) return true
        if (Build.VERSION.SDK_INT < 34) return false
        return context.getSystemService(JobScheduler::class.java).getPendingJob(JOB_ID) != null
    }

    /** Must be called while the app is on screen: Android refuses both kinds of start from the background. */
    fun start(context: Context, wifiOnly: Boolean): Boolean {
        if (running) return true
        if (Build.VERSION.SDK_INT >= 34) return schedule(context, wifiOnly)
        context.startForegroundService(Intent(context, BacklogService::class.java))
        return true
    }

    @RequiresApi(34)
    private fun schedule(context: Context, wifiOnly: Boolean): Boolean {
        val network = NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        // A home server may sit on a Wi-Fi network without internet access, which must still count.
        network.removeCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        // Asked for by default, and never met while a VPN carries the phone's traffic.
        network.removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
        if (wifiOnly) network.addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        val job = JobInfo.Builder(JOB_ID, ComponentName(context, BacklogJobService::class.java))
            .setUserInitiated(true)
            .setRequiredNetwork(network.build())
            .setEstimatedNetworkBytes(JobInfo.NETWORK_BYTES_UNKNOWN.toLong(), JobInfo.NETWORK_BYTES_UNKNOWN.toLong())
            .build()
        return context.getSystemService(JobScheduler::class.java).schedule(job) == JobScheduler.RESULT_SUCCESS
    }

    /** The person pressed Stop: cancel for good, nothing reschedules it. */
    fun stop(context: Context) {
        if (Build.VERSION.SDK_INT >= 34) context.getSystemService(JobScheduler::class.java).cancel(JOB_ID)
        context.stopService(Intent(context, BacklogService::class.java))
        destroyEngine()
        context.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
    }

    fun notification(context: Context, text: String, done: Int, total: Int): Notification {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL_ID, "Transfers", NotificationManager.IMPORTANCE_LOW))
        val builder = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(if (downloading) android.R.drawable.stat_sys_download else android.R.drawable.stat_sys_upload)
            .setContentTitle(if (downloading) "Keeping your albums" else "Backing up to your server")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            // Android counts up from the start of the run, so the time spent is always in view.
            .setWhen(startedAt)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setContentIntent(openApp(context))
            .addAction(
                Notification.Action.Builder(
                    null, "Stop",
                    PendingIntent.getBroadcast(context, 0, Intent(context, BacklogStopReceiver::class.java), PendingIntent.FLAG_IMMUTABLE),
                ).build(),
            )
        if (total > 0) builder.setProgress(total, done, false) else builder.setProgress(0, 0, true)
        return builder.build()
    }

    private fun openApp(context: Context): PendingIntent? {
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return null
        return PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_IMMUTABLE)
    }

    private fun finalNotice(context: Context, title: String, text: String) {
        val notice = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(if (downloading) android.R.drawable.stat_sys_download_done else android.R.drawable.stat_sys_upload_done)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
            .build()
        context.getSystemService(NotificationManager::class.java).notify(DONE_NOTIFICATION_ID, notice)
    }

    /** Starts the Dart side. `finished` runs once, on the main thread, when the Dart run ends by itself. */
    fun runEngine(context: Context, finished: () -> Unit) {
        destroyEngine()
        startedAt = System.currentTimeMillis()
        downloading = true
        val app = context.applicationContext
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(app)
        loader.ensureInitializationComplete(app, null)
        val created = FlutterEngine(app)
        engine = created
        onFinished = finished
        val manager = app.getSystemService(NotificationManager::class.java)
        manager.cancel(DONE_NOTIFICATION_ID)
        MethodChannel(created.dartExecutor.binaryMessenger, "dev.exalt24.stillferry/backlog").setMethodCallHandler { call, result ->
            when (call.method) {
                "progress" -> {
                    val text = call.argument<String>("text") ?: ""
                    val done = call.argument<Int>("done") ?: 0
                    val total = call.argument<Int>("total") ?: 0
                    downloading = call.argument<Boolean>("downloading") ?: false
                    manager.notify(NOTIFICATION_ID, notification(app, text, done, total))
                    result.success(null)
                }
                "finished" -> {
                    finalNotice(app, call.argument<String>("title") ?: "Backup finished", call.argument<String>("text") ?: "")
                    result.success(null)
                    val done = onFinished
                    destroyEngine()
                    done?.invoke()
                }
                else -> result.notImplemented()
            }
        }
        Log.i(TAG, "backlog run starting")
        created.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "package:stillferry/background/backlog.dart", "backlogMain"),
        )
    }

    fun destroyEngine() {
        val old = engine ?: return
        engine = null
        onFinished = null
        // The run locks belong to the engine that is going away.
        RunLock.releaseAll("backlog")
        RunLock.releaseAll("keep:backlog")
        old.destroy()
    }
}

/**
 * One runner per queue in this process: the screen, the WorkManager job and the long run share them.
 * An owner written `queue:who` takes that queue's lock; a bare `who` takes the upload queue's.
 */
object RunLock {
    /** A holder that has not renewed for this long is gone (its engine was torn down mid run). */
    private const val STALE_MS = 120_000L
    private val holders = HashMap<String, Pair<String, Long>>()

    private fun queue(owner: String) = owner.substringBefore(':', "upload")

    @Synchronized
    fun acquire(owner: String): Boolean {
        val now = SystemClock.elapsedRealtime()
        val held = holders[queue(owner)]
        if (held != null && held.first != owner && now - held.second < STALE_MS) return false
        holders[queue(owner)] = owner to now
        return true
    }

    @Synchronized
    fun releaseAll(owner: String) {
        if (holders[queue(owner)]?.first == owner) holders.remove(queue(owner))
    }
}
@RequiresApi(34)
class BacklogJobService : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        setNotification(
            params, Backlog.NOTIFICATION_ID, Backlog.notification(this, "Getting ready", 0, 0),
            JobService.JOB_END_NOTIFICATION_POLICY_REMOVE,
        )
        Backlog.runEngine(this) { jobFinished(params, false) }
        return true
    }

    /** The network went away or the system wants the device back: ask to run again, the queue keeps the place. */
    override fun onStopJob(params: JobParameters): Boolean {
        Log.i(Backlog.TAG, "job stopped, reason ${params.stopReason}")
        Backlog.destroyEngine()
        return params.stopReason != JobParameters.STOP_REASON_USER
    }
}

class BacklogService : Service() {
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = Backlog.notification(this, "Getting ready", 0, 0)
        startForeground(Backlog.NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        if (wake == null) {
            wake = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "stillferry:backlog").apply { acquire(6 * 60 * 60 * 1000L) }
            @Suppress("DEPRECATION")
            wifi = applicationContext.getSystemService(WifiManager::class.java)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "stillferry:backlog").apply { acquire() }
        }
        if (!Backlog.running) Backlog.runEngine(this) { stopSelf() }
        return START_STICKY
    }

    /** Android 15 caps data sync services at six hours a day. The queue keeps the place. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        Backlog.destroyEngine()
        stopSelf()
    }

    override fun onDestroy() {
        wake?.let { if (it.isHeld) it.release() }
        wifi?.let { if (it.isHeld) it.release() }
        Backlog.destroyEngine()
        super.onDestroy()
    }
}

class BacklogStopReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        context.getSharedPreferences("stillferry_media", Context.MODE_PRIVATE).edit()
            .putBoolean(Backlog.STOP_KEY, true)
            .putBoolean(Backlog.STOP_UPLOADS_KEY, true)
            .apply()
        Backlog.stop(context)
    }
}
