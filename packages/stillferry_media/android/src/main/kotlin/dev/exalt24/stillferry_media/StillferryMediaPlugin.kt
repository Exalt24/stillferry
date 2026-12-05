package dev.exalt24.stillferry_media

import android.Manifest
import android.app.Activity
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.Trace
import android.util.Log
import android.provider.MediaStore
import android.provider.Settings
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
import java.util.concurrent.Executors

/**
 * Reads the device photo library through MediaStore and hands it to Dart over one method channel.
 *
 * Listing and thumbnail work runs on a small IO pool and answers on the main thread. `page` takes an
 * `onMainThread` flag that exists only to reproduce the ANR drill documented in docs/anr-drill.md:
 * with it set the same work runs inside the channel handler, which is the Android main thread.
 *
 * The plugin class is also registered in the background engine WorkManager starts, where there is no
 * Activity: listing and thumbnails only need the application context, and only the permission request
 * needs an Activity.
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
            "openAppSettings" -> {
                val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + context.packageName))
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
                result.success(null)
            }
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
            else -> result.notImplemented()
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

    private fun permissionName(): String =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_IMAGES
        else Manifest.permission.READ_EXTERNAL_STORAGE

    private fun prefs() = context.getSharedPreferences("stillferry_media", Context.MODE_PRIVATE)

    private fun permissionStatus(): String {
        val perm = permissionName()
        if (ContextCompat.checkSelfPermission(context, perm) == PackageManager.PERMISSION_GRANTED) return "granted"
        val asked = prefs().getBoolean("asked", false)
        val act = activity
        if (asked && act != null && !ActivityCompat.shouldShowRequestPermissionRationale(act, perm)) return "permanentlyDenied"
        return "denied"
    }

    private fun requestPermission(result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.error("no_activity", "the permission dialog needs a foreground Activity", null)
            return
        }
        if (permissionStatus() == "granted") {
            result.success("granted")
            return
        }
        if (pendingPermission != null) {
            result.error("busy", "a permission request is already open", null)
            return
        }
        pendingPermission = result
        prefs().edit().putBoolean("asked", true).apply()
        ActivityCompat.requestPermissions(act, arrayOf(permissionName()), REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val pending = pendingPermission ?: return true
        pendingPermission = null
        pending.success(permissionStatus())
        return true
    }

    // MediaStore ------------------------------------------------------------------------------

    private val imagesUri: Uri = MediaStore.Images.Media.EXTERNAL_CONTENT_URI

    private fun count(): Int {
        context.contentResolver.query(imagesUri, arrayOf(MediaStore.Images.Media._ID), null, null, null)?.use { return it.count }
        return 0
    }

    /** One page, with a trace slice and a log line that name the thread it ran on and how long it took. */
    private fun timedPage(offset: Int, limit: Int): List<Map<String, Any?>> {
        val started = SystemClock.elapsedRealtime()
        Trace.beginSection("stillferry.media.page")
        try {
            return page(offset, limit)
        } finally {
            Trace.endSection()
            Log.i(TAG, "page offset=$offset limit=$limit thread=${Thread.currentThread().name} tookMs=${SystemClock.elapsedRealtime() - started}")
        }
    }

    private fun page(offset: Int, limit: Int): List<Map<String, Any?>> {
        val projection = arrayOf(
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATE_TAKEN,
            MediaStore.Images.Media.DATE_ADDED,
            MediaStore.Images.Media.DATE_MODIFIED,
            MediaStore.Images.Media.SIZE,
            MediaStore.Images.Media.WIDTH,
            MediaStore.Images.Media.HEIGHT,
            MediaStore.Images.Media.MIME_TYPE,
            MediaStore.Images.Media.DATA,
        )
        val args = Bundle().apply {
            putInt(ContentResolver.QUERY_ARG_LIMIT, limit)
            putInt(ContentResolver.QUERY_ARG_OFFSET, offset)
            putStringArray(ContentResolver.QUERY_ARG_SORT_COLUMNS, arrayOf(MediaStore.Images.Media.DATE_TAKEN, MediaStore.Images.Media._ID))
            putInt(ContentResolver.QUERY_ARG_SORT_DIRECTION, ContentResolver.QUERY_SORT_DIRECTION_DESCENDING)
        }
        val out = ArrayList<Map<String, Any?>>()
        context.contentResolver.query(imagesUri, projection, args, null)?.use { c ->
            val idCol = c.getColumnIndexOrThrow(MediaStore.Images.Media._ID)
            val nameCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME)
            val takenCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_TAKEN)
            val addedCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_ADDED)
            val modCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.DATE_MODIFIED)
            val sizeCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.SIZE)
            val wCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.WIDTH)
            val hCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.HEIGHT)
            val mimeCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.MIME_TYPE)
            val dataCol = c.getColumnIndexOrThrow(MediaStore.Images.Media.DATA)
            while (c.moveToNext()) {
                val path = c.getString(dataCol)
                var width = c.getInt(wCol)
                var height = c.getInt(hCol)
                // MediaStore reports the stored size. A rotated photo must be laid out the other way
                // round, so the EXIF orientation is read per file; this is the per-row cost the ANR
                // drill makes visible when the whole library is walked on the main thread.
                if (path != null && orientationSwapsAxes(path)) {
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
                        "mime" to c.getString(mimeCol),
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
        val uri = ContentUris.withAppendedId(imagesUri, id)
        val bitmap: Bitmap = context.contentResolver.loadThumbnail(uri, Size(px, px), null)
        try {
            val bytes = ByteArrayOutputStream(px * px / 4)
            bitmap.compress(Bitmap.CompressFormat.JPEG, 80, bytes)
            return bytes.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    companion object {
        const val TAG = "StillferryMedia"
        const val CHANNEL = "dev.exalt24.stillferry/media"
        const val REQUEST_CODE = 4211
    }
}
