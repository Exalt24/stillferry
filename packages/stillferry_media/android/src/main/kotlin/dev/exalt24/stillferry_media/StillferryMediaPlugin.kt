package dev.exalt24.stillferry_media

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.ConnectivityManager
import android.os.BatteryManager
import android.provider.DocumentsContract
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.Trace
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import android.util.Size
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.exifinterface.media.ExifInterface
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Reads the device photo and video library through MediaStore and hands it to Dart over one method channel.
 *
 * Listing and thumbnail work runs on a small IO pool and answers on the main thread. `page` takes an
 * `onMainThread` flag that exists only to reproduce the ANR drill documented in docs/anr-drill.md:
 * with it set the same work runs inside the channel handler, which is the Android main thread.
 *
 * The plugin class is also registered in the background engines, where there is no Activity: listing,
 * thumbnails and the run lock only need the application context; permission requests and starting the
 * backlog need an Activity or an app on screen.
 */
class StillferryMediaPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    ActivityAware,
    PluginRegistry.RequestPermissionsResultListener {

    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingPermission: MethodChannel.Result? = null
    private var pendingNotification: MethodChannel.Result? = null
    private val kept by lazy { KeptStore(context) }
    private val io = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "permissionStatus" -> result.success(permissionStatus())
            "requestPermission" -> requestPermission(result)
            "hasMediaLocation" -> result.success(granted(Manifest.permission.ACCESS_MEDIA_LOCATION))
            "openAppSettings" -> open(result, Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + context.packageName)))
            "openUrl" -> open(result, Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url") ?: "")))
            "count" -> runAsync(result, false) { count() }
            "page" -> {
                val offset = call.argument<Int>("offset") ?: 0
                val limit = call.argument<Int>("limit") ?: 500
                val onMain = call.argument<Boolean>("onMainThread") ?: false
                runAsync(result, onMain) { timedPage(offset, limit) }
            }
            "thumbnail" -> {
                val id = (call.argument<Number>("id") ?: 0).toLong()
                val px = call.argument<Int>("size") ?: 256
                runAsync(result, false) { thumbnail(id, px) }
            }
            "acquireRunLock" -> result.success(RunLock.acquire(call.argument<String>("owner") ?: ""))
            "releaseRunLock" -> {
                RunLock.releaseAll(call.argument<String>("owner") ?: "")
                result.success(null)
            }
            "keptList" -> runAsync(result, false) { kept.list(call.argument<String>("folder")) }
            "keptStat" -> {
                val id = (call.argument<Number>("id") ?: 0).toLong()
                runAsync(result, false) { kept.stat(id) }
            }
            "sha1" -> {
                val path = call.argument<String>("path") ?: ""
                runAsync(result, false) { kept.sha1(path) }
            }
            "keptPublish" -> {
                val source = call.argument<String>("source") ?: ""
                val folder = call.argument<String>("folder") ?: ""
                val name = call.argument<String>("name") ?: ""
                val mime = call.argument<String>("mime") ?: ""
                val takenMs = (call.argument<Number>("takenMs") ?: 0).toLong()
                runAsync(result, false) { kept.publish(source, folder, name, mime, takenMs) }
            }
            "keptDelete" -> {
                val id = (call.argument<Number>("id") ?: 0).toLong()
                runAsync(result, false) { kept.delete(id) }
            }
            "freeBytes" -> runAsync(result, false) { kept.freeBytes() }
            "keptMove" -> {
                val id = (call.argument<Number>("id") ?: 0).toLong()
                val folder = call.argument<String>("folder") ?: ""
                runAsync(result, false) { kept.move(id, folder) }
            }
            "stopPressed" -> result.success(prefs().getBoolean(stopKey(call), false))
            "videosUnderMovies" -> result.success(Build.VERSION.SDK_INT < 30)
            "clearStopPressed" -> {
                prefs().edit().remove(stopKey(call)).apply()
                result.success(null)
            }
            "isCharging" -> result.success(context.getSystemService(BatteryManager::class.java).isCharging)
            "isMetered" -> result.success(context.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered)
            // Off the main thread: a server's name may have to be looked up.
            "keyMayTravel" -> {
                val url = call.argument<String>("url") ?: ""
                val trusted = call.argument<List<String>>("trusted") ?: emptyList()
                runAsync(result, false) { HomeNetwork.mayCarryKey(context, url, trusted) }
            }
            "networkId" -> {
                val url = call.argument<String>("url") ?: ""
                runAsync(result, false) { HomeNetwork.id(context, url) }
            }
            "photo" -> {
                val id = (call.argument<Number>("id") ?: 0).toLong()
                val px = call.argument<Int>("size") ?: 2048
                runAsync(result, false) { photo(id, px) }
            }
            "share", "openWith" -> send(result, call.method == "share", (call.argument<Number>("id") ?: 0).toLong(), call.argument<String>("mime") ?: "*/*")
            "forgetAttached" -> runAsync(result, false) {
                context.getSharedPreferences("stillferry_albums", Context.MODE_PRIVATE).edit().clear().commit()
                File(context.cacheDir, "attach").deleteRecursively()
                null
            }
            "rootsChanged" -> {
                context.contentResolver.notifyChange(DocumentsContract.buildRootsUri(context.packageName + ".documents"), null)
                result.success(null)
            }
            "requestNotifications" -> requestNotifications(result)
            "startBacklog" -> try {
                result.success(Backlog.start(context, call.argument<Boolean>("wifiOnly") ?: true))
            } catch (e: Exception) {
                result.error("backlog_error", e.message, null)
            }
            "stopBacklog" -> {
                Backlog.stop(context)
                result.success(null)
            }
            "backlogState" -> result.success(if (Backlog.running) "running" else if (Backlog.scheduled(context)) "waiting" else "idle")
            else -> result.notImplemented()
        }
    }

    private fun stopKey(call: MethodCall) =
        if (call.argument<Boolean>("uploads") == true) Backlog.STOP_UPLOADS_KEY else Backlog.STOP_KEY

    private fun open(result: MethodChannel.Result, intent: Intent) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
            result.success(true)
        } catch (e: ActivityNotFoundException) {
            result.success(false)
        }
    }

    /** Hands a media library file to another app through its own sheet, with read access to that one file. */
    private fun send(result: MethodChannel.Result, share: Boolean, id: Long, mime: String) {
        val act = activity ?: return result.success(false)
        try {
            val uri = mediaUri(id)
            val intent = if (share) {
                Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri)
            } else {
                Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
            }
            intent.clipData = ClipData.newRawUri(null, uri)
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            act.startActivity(Intent.createChooser(intent, null))
            result.success(true)
        } catch (e: ActivityNotFoundException) {
            result.success(false)
        } catch (e: SecurityException) {
            result.success(false)
        }
    }

    private fun runAsync(result: MethodChannel.Result, onMainThread: Boolean, work: () -> Any?) {
        if (onMainThread) {
            deliver(result, work)
            return
        }
        io.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("media_error", e.message, null) }
            }
        }
    }

    private fun deliver(result: MethodChannel.Result, work: () -> Any?) {
        try {
            result.success(work())
        } catch (e: Exception) {
            result.error("media_error", e.message, null)
        }
    }

    // Permission flow -------------------------------------------------------------------------

    private fun granted(permission: String) =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    /** The permissions that must all be held to see the whole library. */
    private fun required(): List<String> =
        if (Build.VERSION.SDK_INT >= 33) listOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
        else listOf(Manifest.permission.READ_EXTERNAL_STORAGE)

    private fun prefs() = context.getSharedPreferences("stillferry_media", Context.MODE_PRIVATE)

    /** `limited`: Android 14 "Select photos and videos", where only the picked items are visible. */
    private fun permissionStatus(): String {
        if (required().all { granted(it) }) return "granted"
        if (Build.VERSION.SDK_INT >= 34 && granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)) return "limited"
        val asked = prefs().getBoolean("asked2", false)
        val act = activity
        if (asked && act != null && required().none { granted(it) || ActivityCompat.shouldShowRequestPermissionRationale(act, it) }) {
            return "permanentlyDenied"
        }
        return "denied"
    }

    private fun requestPermission(result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.error("no_activity", "the permission dialog needs a foreground Activity", null)
            return
        }
        if (pendingPermission != null) {
            result.error("busy", "a permission request is already open", null)
            return
        }
        pendingPermission = result
        prefs().edit().putBoolean("asked2", true).apply()
        // Without ACCESS_MEDIA_LOCATION Android blanks the GPS tags in every file read, so the copy on the
        // server would lose where it was taken and would not match the same file sent by another app.
        val wanted = required() + Manifest.permission.ACCESS_MEDIA_LOCATION +
            if (Build.VERSION.SDK_INT >= 34) listOf(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) else emptyList()
        ActivityCompat.requestPermissions(act, wanted.toTypedArray(), REQUEST_CODE)
    }

    private fun requestNotifications(result: MethodChannel.Result) {
        val act = activity
        if (Build.VERSION.SDK_INT < 33 || granted(Manifest.permission.POST_NOTIFICATIONS) || act == null || pendingNotification != null) {
            result.success(null)
            return
        }
        pendingNotification = result
        ActivityCompat.requestPermissions(act, arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_CODE)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode == NOTIFICATION_CODE) {
            pendingNotification?.success(null)
            pendingNotification = null
            return true
        }
        if (requestCode != REQUEST_CODE) return false
        val pending = pendingPermission ?: return true
        pendingPermission = null
        pending.success(permissionStatus())
        return true
    }

    // MediaStore ------------------------------------------------------------------------------

    private val filesUri: Uri = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL)

    private val mediaOnly =
        "${MediaStore.Files.FileColumns.MEDIA_TYPE} IN " +
            "(${MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE}, ${MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO})"

    private fun count(): Int {
        context.contentResolver.query(filesUri, arrayOf(MediaStore.MediaColumns._ID), mediaOnly, null, null)?.use { return it.count }
        return 0
    }

    /** One page, with a trace slice and a log line that name the thread it ran on and how long it took. */
    private fun timedPage(offset: Int, limit: Int): List<Map<String, Any?>> {
        val started = SystemClock.elapsedRealtime()
        Trace.beginSection("stillferry.media.page")
        var rows = -1
        try {
            return page(offset, limit).also { rows = it.size }
        } finally {
            Trace.endSection()
            Log.i(TAG, "page offset=$offset limit=$limit rows=$rows thread=${Thread.currentThread().name} tookMs=${SystemClock.elapsedRealtime() - started}")
        }
    }

    private fun page(offset: Int, limit: Int): List<Map<String, Any?>> {
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.DATE_TAKEN,
            MediaStore.MediaColumns.DATE_ADDED,
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.WIDTH,
            MediaStore.MediaColumns.HEIGHT,
            MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.DATA,
        )
        // Android 10 ignores the limit and offset arguments and takes them on the address instead.
        val old = Build.VERSION.SDK_INT < Build.VERSION_CODES.R
        val from = if (old) filesUri.buildUpon().appendQueryParameter("limit", "$offset,$limit").build() else filesUri
        val args = Bundle().apply {
            putString(ContentResolver.QUERY_ARG_SQL_SELECTION, mediaOnly)
            if (!old) {
                putInt(ContentResolver.QUERY_ARG_LIMIT, limit)
                putInt(ContentResolver.QUERY_ARG_OFFSET, offset)
            }
            putStringArray(ContentResolver.QUERY_ARG_SORT_COLUMNS, arrayOf(MediaStore.MediaColumns.DATE_TAKEN, MediaStore.MediaColumns._ID))
            putInt(ContentResolver.QUERY_ARG_SORT_DIRECTION, ContentResolver.QUERY_SORT_DIRECTION_DESCENDING)
        }
        val out = ArrayList<Map<String, Any?>>()
        context.contentResolver.query(from, projection, args, null)?.use { c ->
            val idCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val nameCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val takenCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_TAKEN)
            val addedCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_ADDED)
            val modCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)
            val sizeCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
            val wCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.WIDTH)
            val hCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.HEIGHT)
            val mimeCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.MIME_TYPE)
            val dataCol = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DATA)
            while (c.moveToNext()) {
                val path = c.getString(dataCol)
                val mime = c.getString(mimeCol) ?: ""
                var width = c.getInt(wCol)
                var height = c.getInt(hCol)
                // MediaStore reports the stored size. A rotated photo must be laid out the other way
                // round, so the EXIF orientation is read per file; this is the per-row cost the ANR
                // drill makes visible when the whole library is walked on the main thread.
                if (path != null && mime.startsWith("image/") && orientationSwapsAxes(path)) {
                    val t = width; width = height; height = t
                }
                var taken = c.getLong(takenCol)
                if (taken <= 0L) taken = c.getLong(modCol) * 1000L
                if (taken <= 0L) taken = c.getLong(addedCol) * 1000L
                out.add(
                    mapOf(
                        "id" to c.getLong(idCol),
                        "name" to c.getString(nameCol),
                        "takenMs" to taken,
                        "modifiedMs" to c.getLong(modCol) * 1000L,
                        "size" to c.getLong(sizeCol),
                        "width" to width,
                        "height" to height,
                        "mime" to mime,
                        "path" to path,
                    )
                )
            }
        }
        return out
    }

    private fun orientationSwapsAxes(path: String): Boolean = try {
        val o = ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        o == ExifInterface.ORIENTATION_ROTATE_90 || o == ExifInterface.ORIENTATION_ROTATE_270 ||
            o == ExifInterface.ORIENTATION_TRANSPOSE || o == ExifInterface.ORIENTATION_TRANSVERSE
    } catch (e: Exception) {
        false
    }

    private fun thumbnail(id: Long, px: Int): ByteArray {
        val bitmap: Bitmap = context.contentResolver.loadThumbnail(mediaUri(id), Size(px, px), null)
        try {
            val bytes = ByteArrayOutputStream(px * px / 4)
            bitmap.compress(Bitmap.CompressFormat.JPEG, 80, bytes)
            return bytes.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    /** The whole picture for looking at, decoded through the content address so no file path is needed. */
    private fun photo(id: Long, max: Int): ByteArray {
        val source = ImageDecoder.createSource(context.contentResolver, mediaUri(id))
        val bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            val longest = maxOf(info.size.width, info.size.height)
            if (longest > max) decoder.setTargetSize(info.size.width * max / longest, info.size.height * max / longest)
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        try {
            val bytes = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, 92, bytes)
            return bytes.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    /** loadThumbnail wants the image or video collection's own address, not the generic file one. */
    private fun mediaUri(id: Long): Uri {
        val file = ContentUris.withAppendedId(filesUri, id)
        val video = context.contentResolver.getType(file)?.startsWith("video/") == true
        val collection = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        return ContentUris.withAppendedId(collection, id)
    }

    companion object {
        const val TAG = "StillferryMedia"
        const val CHANNEL = "dev.exalt24.stillferry/media"
        const val REQUEST_CODE = 4211
        const val NOTIFICATION_CODE = 4215
    }
}
