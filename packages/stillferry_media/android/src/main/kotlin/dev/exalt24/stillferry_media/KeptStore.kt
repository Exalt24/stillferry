package dev.exalt24.stillferry_media

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.content.ContentResolver
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.provider.MediaStore
import java.io.File
import java.security.MessageDigest

/**
 * The files this app writes into `Pictures/Stillferry/<folder>/`, as ordinary media every app can see.
 *
 * Writing, reading and deleting a file the app created needs no permission. Every change is limited to
 * that directory, so a wrong id can never reach a photo the person took.
 */
class KeptStore(private val context: Context) {
    private val resolver get() = context.contentResolver

    private val files: Uri = MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

    private val columns = arrayOf(
        MediaStore.MediaColumns._ID,
        MediaStore.MediaColumns.DISPLAY_NAME,
        MediaStore.MediaColumns.RELATIVE_PATH,
        MediaStore.MediaColumns.SIZE,
        MediaStore.MediaColumns.DATE_MODIFIED,
        MediaStore.MediaColumns.DATA,
    )

    private fun row(c: android.database.Cursor): Map<String, Any?> = mapOf(
        "id" to c.getLong(0),
        "name" to c.getString(1),
        "folder" to (c.getString(2) ?: "").removePrefix(ROOT).removePrefix(MOVIES).trimEnd('/'),
        "size" to c.getLong(3),
        "modifiedMs" to c.getLong(4) * 1000L,
        "path" to c.getString(5),
    )

    /** Every published file under the app's directory that the app can see, without any permission: its own. */
    fun list(folder: String?): List<Map<String, Any?>> {
        val one = if (folder == null) "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?" else "${MediaStore.MediaColumns.RELATIVE_PATH} = ?"
        val args = listOf(ROOT, MOVIES).map { if (folder == null) "$it%" else "$it$folder/" }
        val out = ArrayList<Map<String, Any?>>()
        resolver.query(files, columns, "$one OR $one", args.toTypedArray(), null)?.use { c ->
            while (c.moveToNext()) out.add(row(c))
        }
        return out
    }

    /** Asked by id a trashed file answers too, so Android 11 and later say that it is in the trash. */
    fun stat(id: Long): Map<String, Any?>? {
        val trashable = Build.VERSION.SDK_INT >= 30
        val wanted = if (trashable) columns + MediaStore.MediaColumns.IS_TRASHED else columns
        resolver.query(ContentUris.withAppendedId(files, id), wanted, null, null, null)?.use { c ->
            if (c.moveToFirst()) return row(c) + ("trashed" to (trashable && c.getInt(columns.size) == 1))
        }
        return null
    }

    /**
     * Copies [source] into the media library. The entry stays pending, invisible to other apps, until the
     * last byte is written, so a kill in the middle never leaves half a photo in a gallery.
     */
    fun publish(source: String, folder: String, name: String, mime: String, takenMs: Long): Map<String, Any?> {
        require(folder.isNotEmpty() && '/' !in folder && folder != "." && folder != "..") { "bad folder" }
        val video = mime.startsWith("video/")
        val collection = if (video) {
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${root(video)}$folder/")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        dropUnfinished("${root(video)}$folder/", name)
        val uri = resolver.insert(collection, values) ?: error("the media library refused $name")
        try {
            resolver.openOutputStream(uri, "w").use { out ->
                requireNotNull(out) { "cannot open $name for writing" }
                File(source).inputStream().use { it.copyTo(out, 1 shl 20) }
            }
            // A file with no capture date of its own is sorted by its modified time, so that is set to the
            // date the server holds.
            path(uri)?.let { if (takenMs > 0) File(it).setLastModified(takenMs) }
            resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        return stat(ContentUris.parseId(uri)) ?: error("$name was written but cannot be read back")
    }

    /** A run killed while copying leaves a pending entry nobody sees. It is this app's and goes. */
    private fun dropUnfinished(relative: String, name: String) {
        val args = Bundle().apply {
            putString(
                ContentResolver.QUERY_ARG_SQL_SELECTION,
                "${MediaStore.MediaColumns.RELATIVE_PATH} = ? AND ${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND ${MediaStore.MediaColumns.IS_PENDING} = 1",
            )
            putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, arrayOf(relative, name))
            if (Build.VERSION.SDK_INT >= 30) putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_INCLUDE)
        }
        @Suppress("DEPRECATION")
        val where = if (Build.VERSION.SDK_INT >= 30) files else MediaStore.setIncludePending(files)
        val ids = ArrayList<Long>()
        resolver.query(where, arrayOf(MediaStore.MediaColumns._ID), args, null)?.use { c ->
            while (c.moveToNext()) ids.add(c.getLong(0))
        }
        for (id in ids) {
            try {
                resolver.delete(ContentUris.withAppendedId(files, id), null, null)
            } catch (e: SecurityException) {
                // Left by an earlier install: Android expires it by itself.
            }
        }
    }

    /** Moves one of the app's own files to another of its folders. Null when Android would not. */
    fun move(id: Long, folder: String): Map<String, Any?>? {
        require(folder.isNotEmpty() && '/' !in folder && folder != "." && folder != "..") { "bad folder" }
        val found = stat(id) ?: return null
        val path = found["path"] as String? ?: return null
        if (!ours(path)) return null
        val values = ContentValues().apply { put(MediaStore.MediaColumns.RELATIVE_PATH, "${root("/$MOVIES" in path)}$folder/") }
        return try {
            if (resolver.update(ContentUris.withAppendedId(files, id), values, null, null) > 0) stat(id) else null
        } catch (e: Exception) {
            null
        }
    }

    private fun path(uri: Uri): String? {
        resolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0)
        }
        return null
    }

    /** Deletes one file of the app's own directory. True when it is gone, whether or not this call did it. */
    fun delete(id: Long): Boolean {
        val found = stat(id) ?: return true
        val relative = (found["path"] as String?) ?: return false
        if (!ours(relative)) return false
        return try {
            val gone = resolver.delete(ContentUris.withAppendedId(files, id), null, null) > 0
            // An emptied album folder goes too. `delete` refuses a folder that still holds anything.
            if (gone) File(relative).parentFile?.takeIf { it.list()?.isEmpty() == true }?.delete()
            gone
        } catch (e: SecurityException) {
            // Written by an earlier install: Android no longer counts it as this app's file.
            false
        }
    }

    fun freeBytes(): Long = StatFs(context.filesDir.absolutePath).availableBytes

    private fun ours(path: String) = "/$ROOT" in path || "/$MOVIES" in path

    /** Android 10 takes no video under Pictures. */
    private fun root(video: Boolean) = if (video && Build.VERSION.SDK_INT < 30) MOVIES else ROOT

    /**
     * SHA-1 of the media file at [path], read through the media library. Android 10 does not let an app
     * open shared storage by path, only by the library's entry.
     */
    fun sha1(path: String): String {
        val id = resolver.query(files, arrayOf(MediaStore.MediaColumns._ID), "${MediaStore.MediaColumns.DATA} = ?", arrayOf(path), null)
            ?.use { c -> if (c.moveToFirst()) c.getLong(0) else null }
            ?: error("$path is not in the media library")
        val digest = MessageDigest.getInstance("SHA-1")
        resolver.openInputStream(ContentUris.withAppendedId(files, id)).use { input ->
            requireNotNull(input) { "cannot open $path" }
            val buffer = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    companion object {
        const val ROOT = "Pictures/Stillferry/"
        const val MOVIES = "Movies/Stillferry/"
    }
}
