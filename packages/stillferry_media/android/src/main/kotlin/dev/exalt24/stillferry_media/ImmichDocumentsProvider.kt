package dev.exalt24.stillferry_media

import android.content.ContentUris
import android.content.Context
import android.content.res.AssetFileDescriptor
import android.graphics.Bitmap
import android.util.Size
import android.database.Cursor
import android.database.MatrixCursor
import android.database.sqlite.SQLiteDatabase
import android.graphics.Point
import android.net.ConnectivityManager
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import android.provider.MediaStore
import android.util.Base64
import android.util.Log
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.security.KeyStore
import java.time.Instant
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLException
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import org.json.JSONArray
import org.json.JSONObject

/**
 * The server's albums as folders in Android's file picker, so any app can attach a photo that is not on
 * the phone.
 *
 * Only the system picker may call this (`MANAGE_DOCUMENTS` in the manifest), and the app that asked gets
 * the one file the person chose. The address, the key and the accepted certificate are read from the
 * app's database and never leave this process. A file kept on the phone is handed over from there, so it
 * can be attached with no server.
 */
class ImmichDocumentsProvider : DocumentsProvider() {

    private class Server(val url: String, val key: String, val pin: String?, val home: List<String>)

    /** A plain HTTP server, and a network the person has not called theirs: the key stays here. */
    private class Away : IOException("Waiting for your home network. Open Stillferry to allow this one.")

    /** The server answered, so it is there: what it answered is not "not reachable". */
    private class Refused(val status: Int) : IOException(
        if (status == 401 || status == 403) "The server refused your key" else "The server answered $status",
    )

    private class Asset(
        val id: String,
        val name: String,
        val mime: String,
        val size: Long,
        val takenMs: Long,
        /** Lower case hex SHA-1 of the original. */
        val checksum: String,
    )

    override fun onCreate() = true

    // What is in the app's database ------------------------------------------------------------

    private fun <T> database(fallback: T, read: (SQLiteDatabase) -> T): T {
        val file = context!!.getDatabasePath("stillferry.db")
        if (!file.exists()) return fallback
        return try {
            SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READWRITE).use(read)
        } catch (e: Exception) {
            Log.w(TAG, "database: ${e.javaClass.simpleName}")
            fallback
        }
    }

    private fun setting(db: SQLiteDatabase, key: String): String? =
        db.rawQuery("SELECT value FROM settings WHERE key = ?", arrayOf(key)).use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }

    /** Null while signed out or while the person has switched this off. */
    private fun server(): Server? = database<Server?>(null) { db ->
        val url = setting(db, "server_url")
        val key = setting(db, "api_key")
        if (url.isNullOrEmpty() || key.isNullOrEmpty() || setting(db, "attach_off") == "1") null
        else Server(url.trimEnd('/'), key, setting(db, "cert_sha256"), list(setting(db, "home_networks")))
    }

    private fun list(json: String?): List<String> = runCatching {
        val array = JSONArray(json ?: "[]")
        (0 until array.length()).map { array.getString(it) }
    }.getOrDefault(emptyList())

    private fun requireServer() = server() ?: throw FileNotFoundException("Open Stillferry and connect your server")

    private fun row(c: Cursor) = Asset(c.getString(0), c.getString(1), c.getString(2), c.getLong(3), c.getLong(4), c.getString(5))

    private val assetColumns = "asset_id, name, mime, size, taken_ms, checksum"

    private fun keptMembers(albumId: String): List<Asset> = database(emptyList()) { db ->
        db.rawQuery("SELECT $assetColumns FROM kept_members WHERE album_id = ? ORDER BY taken_ms DESC", arrayOf(albumId)).use { c ->
            buildList { while (c.moveToNext()) add(row(c)) }
        }
    }

    private fun keptAsset(assetId: String): Asset? = database<Asset?>(null) { db ->
        db.rawQuery("SELECT $assetColumns FROM kept_members WHERE asset_id = ? LIMIT 1", arrayOf(assetId)).use { c ->
            if (c.moveToFirst()) row(c) else null
        }
    }

    /** Kept albums, not rules: rules are not albums on the server. */
    private fun keptAlbums(): List<Pair<String, String>> = database(emptyList()) { db ->
        db.rawQuery("SELECT id, name FROM kept_albums WHERE id NOT LIKE 'rule:%' ORDER BY name COLLATE NOCASE", null).use { c ->
            buildList { while (c.moveToNext()) add(c.getString(0) to c.getString(1)) }
        }
    }

    /** The media library id of the file kept on this phone with these bytes. State 2 is "done". */
    private fun keptFile(checksum: String): Long? = database<Long?>(null) { db ->
        db.rawQuery("SELECT media_id FROM kept_files WHERE checksum = ? AND state = 2 AND media_id IS NOT NULL", arrayOf(checksum)).use { c ->
            if (c.moveToFirst()) c.getLong(0) else null
        }
    }

    // The server ---------------------------------------------------------------------------------

    private fun sha256(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    /**
     * The same rule as in the app: a certificate the phone trusts is accepted, and besides that only the
     * one whose fingerprint the person confirmed.
     */
    private fun trustPinned(connection: HttpsURLConnection, pin: String) {
        val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        factory.init(null as KeyStore?)
        val system = factory.trustManagers.filterIsInstance<X509TrustManager>().first()
        val manager = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<X509Certificate>, type: String) = system.checkClientTrusted(chain, type)
            override fun getAcceptedIssuers(): Array<X509Certificate> = system.acceptedIssuers
            override fun checkServerTrusted(chain: Array<X509Certificate>, type: String) {
                try {
                    system.checkServerTrusted(chain, type)
                } catch (e: CertificateException) {
                    if (chain.isEmpty() || sha256(chain[0].encoded) != pin) throw e
                }
            }
        }
        connection.sslSocketFactory = SSLContext.getInstance("TLS").apply { init(null, arrayOf(manager), null) }.socketFactory
        val usual = HttpsURLConnection.getDefaultHostnameVerifier()
        connection.setHostnameVerifier { host, session ->
            usual.verify(host, session) || sha256(session.peerCertificates[0].encoded) == pin
        }
    }

    private fun open(server: Server, path: String, body: JSONObject? = null): HttpURLConnection {
        if (!HomeNetwork.mayCarryKey(context!!, server.url, server.home)) throw Away()
        val connection = URL(server.url + "/api" + path).openConnection() as HttpURLConnection
        if (connection is HttpsURLConnection && server.pin != null) trustPinned(connection, server.pin)
        connection.connectTimeout = 10_000
        connection.readTimeout = 30_000
        // A redirect would carry the key to wherever it points.
        connection.instanceFollowRedirects = false
        connection.setRequestProperty("x-api-key", server.key)
        if (body != null) {
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(body.toString().toByteArray()) }
        }
        val status = connection.responseCode
        if (status !in 200..299) {
            connection.disconnect()
            throw Refused(status)
        }
        return connection
    }

    private fun text(server: Server, path: String, body: JSONObject? = null) =
        open(server, path, body).inputStream.bufferedReader().use { it.readText() }

    private fun parse(json: JSONObject): Asset {
        val name = json.optString("originalFileName", "file")
        val type = json.optString("originalMimeType")
        val mime = if (type.startsWith("image/") || type.startsWith("video/")) type
        else if (json.optString("type") == "VIDEO") "video/mp4" else "image/jpeg"
        val taken = json.optString("fileCreatedAt", json.optString("createdAt"))
        return Asset(
            id = json.getString("id"),
            name = name,
            mime = mime,
            size = json.optJSONObject("exifInfo")?.optLong("fileSizeInByte") ?: 0L,
            takenMs = runCatching { Instant.parse(taken).toEpochMilli() }.getOrDefault(0L),
            checksum = Base64.decode(json.getString("checksum"), Base64.DEFAULT).joinToString("") { "%02x".format(it) },
        )
    }

    private fun albumAssets(server: Server, albumId: String): List<Asset> {
        val out = LinkedHashMap<String, Asset>()
        var next: Pair<String, Any> = "page" to 1
        while (true) {
            val body = JSONObject()
                .put("albumIds", JSONArray().put(albumId))
                .put("size", 1000)
                .put("withExif", true)
                .put(next.first, next.second)
            val assets = JSONObject(text(server, "/search/metadata", body)).getJSONObject("assets")
            val items = assets.getJSONArray("items")
            for (i in 0 until items.length()) {
                val item = items.getJSONObject(i)
                val visibility = item.optString("visibility")
                if (item.optBoolean("isTrashed") || visibility == "hidden" || visibility == "locked") continue
                val asset = parse(item)
                out[asset.id] = asset
            }
            next = when {
                !assets.isNull("nextCursor") -> "cursor" to assets.getString("nextCursor")
                !assets.isNull("nextPage") -> "page" to assets.getString("nextPage").toInt()
                else -> return out.values.toList()
            }
        }
    }

    private fun albums(server: Server): List<Pair<String, String>> {
        val json = JSONArray(text(server, "/albums"))
        return (0 until json.length())
            .map { json.getJSONObject(it) }
            .map { it.getString("id") to it.optString("albumName") }
            .sortedBy { it.second.lowercase() }
    }

    /** Album names as last listed, so a folder keeps its name while the server is away. */
    private fun names() = context!!.getSharedPreferences("stillferry_albums", Context.MODE_PRIVATE)

    private fun asset(id: String): Asset = keptAsset(id) ?: try {
        parse(JSONObject(text(requireServer(), "/assets/$id")))
    } catch (e: IOException) {
        throw FileNotFoundException(e.message)
    }

    // The documents ------------------------------------------------------------------------------

    private val rootColumns = arrayOf(
        Root.COLUMN_ROOT_ID, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_TITLE, Root.COLUMN_SUMMARY,
        Root.COLUMN_FLAGS, Root.COLUMN_ICON, Root.COLUMN_MIME_TYPES,
    )

    private val documentColumns = arrayOf(
        Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE,
        Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS,
    )

    /** Why a list from the server could not be had, in one sentence. */
    private fun why(e: Exception) = when {
        e is Refused && (e.status == 401 || e.status == 403) -> "The server refused your key. Open Stillferry and enter a new one."
        e is Refused -> "Your server had a problem (${e.status})."
        e is SSLException -> "The server's certificate is not the one you accepted."
        e is Away -> "Waiting for your home network."
        else -> "Your server is not reachable."
    }

    /** "Wi-Fi only" is on and the network in use is metered. */
    private fun heldForWifi(): Boolean =
        database<String?>(null) { db -> setting(db, "wifi_only") } != "0" &&
            context!!.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered

    /** A cursor that can say why it is short. */
    private class Listing(columns: Array<out String>) : MatrixCursor(columns) {
        var error: String? = null
        var info: String? = null

        override fun getExtras(): Bundle = Bundle().apply {
            error?.let { putString(DocumentsContract.EXTRA_ERROR, it) }
            info?.let { putString(DocumentsContract.EXTRA_INFO, it) }
        }
    }

    override fun queryRoots(projection: Array<out String>?): Cursor {
        val cursor = MatrixCursor(projection ?: rootColumns)
        if (server() == null) return cursor
        cursor.newRow()
            .add(Root.COLUMN_ROOT_ID, "immich")
            .add(Root.COLUMN_DOCUMENT_ID, ROOT_ID)
            .add(Root.COLUMN_TITLE, "Stillferry")
            .add(Root.COLUMN_SUMMARY, "Your Immich albums")
            .add(Root.COLUMN_FLAGS, 0)
            .add(Root.COLUMN_ICON, context!!.applicationInfo.icon)
            .add(Root.COLUMN_MIME_TYPES, "image/*\nvideo/*")
        return cursor
    }

    private fun addFolder(cursor: MatrixCursor, id: String, name: String) {
        cursor.newRow()
            .add(Document.COLUMN_DOCUMENT_ID, id)
            .add(Document.COLUMN_DISPLAY_NAME, name)
            .add(Document.COLUMN_MIME_TYPE, Document.MIME_TYPE_DIR)
            .add(Document.COLUMN_FLAGS, 0)
    }

    private fun addAsset(cursor: MatrixCursor, asset: Asset) {
        cursor.newRow()
            .add(Document.COLUMN_DOCUMENT_ID, ASSET + asset.id)
            .add(Document.COLUMN_DISPLAY_NAME, asset.name)
            .add(Document.COLUMN_MIME_TYPE, asset.mime)
            .add(Document.COLUMN_SIZE, asset.size)
            .add(Document.COLUMN_LAST_MODIFIED, asset.takenMs)
            .add(Document.COLUMN_FLAGS, Document.FLAG_SUPPORTS_THUMBNAIL)
    }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor {
        val cursor = MatrixCursor(projection ?: documentColumns)
        when {
            documentId == ROOT_ID -> addFolder(cursor, ROOT_ID, "Stillferry")
            documentId.startsWith(ALBUM) -> {
                val id = documentId.removePrefix(ALBUM)
                val name = keptAlbums().firstOrNull { it.first == id }?.second
                    ?: names().getString(id, null)
                    ?: server()?.let { s -> runCatching { JSONObject(text(s, "/albums/$id")).optString("albumName") }.getOrNull() }
                addFolder(cursor, documentId, name ?: "Album")
            }
            else -> addAsset(cursor, asset(documentId.removePrefix(ASSET)))
        }
        return cursor
    }

    override fun queryChildDocuments(parentDocumentId: String, projection: Array<out String>?, sortOrder: String?): Cursor {
        val cursor = Listing(projection ?: documentColumns)
        val server = server() ?: return cursor
        if (parentDocumentId == ROOT_ID) {
            val albums = try {
                albums(server).also { found ->
                    names().edit().clear().apply { for ((id, name) in found) putString(id, name) }.apply()
                }
            } catch (e: Exception) {
                cursor.error = "${why(e)} These albums are on this phone."
                keptAlbums()
            }
            for ((id, name) in albums) addFolder(cursor, ALBUM + id, name)
        } else {
            val albumId = parentDocumentId.removePrefix(ALBUM)
            val assets = try {
                albumAssets(server, albumId)
            } catch (e: Exception) {
                cursor.error = "${why(e)} Only kept files can be attached."
                keptMembers(albumId).filter { keptFile(it.checksum) != null }
            }
            for (asset in assets) addAsset(cursor, asset)
            if (heldForWifi()) cursor.info = "Wi-Fi only is on: on mobile data, only files already on this phone can be attached."
        }
        return cursor
    }

    private fun cacheDir() = File(context!!.cacheDir, "attach").apply { mkdirs() }

    /** Files handed out earlier are dropped after an hour. A reader that still has one open keeps it. */
    private fun clearOld() {
        val cutoff = System.currentTimeMillis() - 3_600_000
        cacheDir().listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
    }

    /** Downloads the original and checks it is byte for byte what the server holds. */
    private fun download(server: Server, asset: Asset, signal: CancellationSignal?): File {
        clearOld()
        val target = File(cacheDir(), asset.checksum)
        if (target.exists()) return target
        if (heldForWifi()) throw IOException("Wi-Fi only is on in Stillferry. Connect to Wi-Fi to attach this file.")
        val part = File.createTempFile("part", null, cacheDir())
        try {
            val digest = MessageDigest.getInstance("SHA-1")
            val connection = open(server, "/assets/${asset.id}/original")
            try {
                connection.inputStream.use { input ->
                    part.outputStream().use { out ->
                        val buffer = ByteArray(1 shl 16)
                        while (true) {
                            signal?.throwIfCanceled()
                            val n = input.read(buffer)
                            if (n < 0) break
                            digest.update(buffer, 0, n)
                            out.write(buffer, 0, n)
                        }
                    }
                }
            } finally {
                connection.disconnect()
            }
            val got = digest.digest().joinToString("") { "%02x".format(it) }
            if (got != asset.checksum) throw IOException("The copy was damaged")
            if (!part.renameTo(target)) throw IOException("Cannot save the file")
            return target
        } finally {
            part.delete()
        }
    }

    override fun openDocument(documentId: String, mode: String, signal: CancellationSignal?): ParcelFileDescriptor {
        if (mode != "r") throw UnsupportedOperationException("Read only")
        val server = requireServer()
        val asset = asset(documentId.removePrefix(ASSET))
        keptFile(asset.checksum)?.let { id ->
            val uri = ContentUris.withAppendedId(MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), id)
            // Gone or removed by the person: the server still has it.
            runCatching { context!!.contentResolver.openFileDescriptor(uri, "r") }.getOrNull()?.let { return it }
        }
        return try {
            ParcelFileDescriptor.open(download(server, asset, signal), ParcelFileDescriptor.MODE_READ_ONLY)
        } catch (e: IOException) {
            throw FileNotFoundException(e.message)
        }
    }

    override fun openDocumentThumbnail(documentId: String, sizeHint: Point, signal: CancellationSignal?): AssetFileDescriptor {
        val server = requireServer()
        val id = documentId.removePrefix(ASSET)
        val file = File(cacheDir(), "thumb-$id")
        if (!file.exists() && !thumbnailFromPhone(id, sizeHint, file)) {
            try {
                val connection = open(server, "/assets/$id/thumbnail?size=thumbnail")
                val part = File.createTempFile("part", null, cacheDir())
                connection.inputStream.use { input -> part.outputStream().use { input.copyTo(it) } }
                part.renameTo(file)
            } catch (e: IOException) {
                throw FileNotFoundException(e.message)
            }
        }
        val opened = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        return AssetFileDescriptor(opened, 0, AssetFileDescriptor.UNKNOWN_LENGTH)
    }

    /** A kept file has its picture on the phone already, with no server. */
    private fun thumbnailFromPhone(assetId: String, size: Point, out: File): Boolean {
        val kept = keptAsset(assetId)?.let { keptFile(it.checksum) } ?: return false
        val uri = ContentUris.withAppendedId(
            if (keptAsset(assetId)!!.mime.startsWith("video/")) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            else MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            kept,
        )
        return runCatching {
            val wanted = Size(size.x.coerceAtLeast(96), size.y.coerceAtLeast(96))
            val bitmap = context!!.contentResolver.loadThumbnail(uri, wanted, null)
            out.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 85, it) }
        }.getOrDefault(false)
    }

    companion object {
        private const val TAG = "StillferryDocuments"
        const val ROOT_ID = "root"
        const val ALBUM = "album:"
        const val ASSET = "asset:"
    }
}
