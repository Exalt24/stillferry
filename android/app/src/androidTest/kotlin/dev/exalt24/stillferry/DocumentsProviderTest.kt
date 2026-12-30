package dev.exalt24.stillferry

import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.net.NetworkCapabilities
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.exalt24.stillferry_media.HomeNetwork
import java.security.MessageDigest
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The file picker's side of the documents provider, against a running Immich server.
 *
 *     ./gradlew connectedDebugAndroidTest \
 *       -Pandroid.testInstrumentationRunnerArguments.url=http://10.0.2.2:2283 \
 *       -Pandroid.testInstrumentationRunnerArguments.key=... \
 *       -Pandroid.testInstrumentationRunnerArguments.album=Trip \
 *       -Pandroid.testInstrumentationRunnerArguments.sha1=...      (of one file of the album)
 *       -Pandroid.testInstrumentationRunnerArguments.file=...      (that file's name)
 */
@RunWith(AndroidJUnit4::class)
class DocumentsProviderTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val args = InstrumentationRegistry.getArguments()
    private val authority = context.packageName + ".documents"
    private val key = args.getString("key")!!

    /**
     * Writes the settings the app would have written when the person pressed Connect, on this network.
     * [named] false leaves out the network it was done on, which plain http needs.
     */
    private fun settings(vararg pairs: Pair<String, String>, named: Boolean = true) {
        val url = pairs.toMap()["server_url"]
        val network = url?.let { HomeNetwork.id(context, it) }
        val all = pairs.toList() + listOfNotNull(network?.takeIf { named }?.let { "home_networks" to JSONArray(listOf(it)).toString() })
        val file = context.getDatabasePath("stillferry.db")
        file.parentFile!!.mkdirs()
        SQLiteDatabase.openOrCreateDatabase(file, null).use { db ->
            db.execSQL("CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)")
            db.execSQL("DELETE FROM settings")
            for ((k, v) in all) db.execSQL("INSERT INTO settings(key, value) VALUES(?, ?)", arrayOf(k, v))
        }
    }

    @Before
    fun connect() = settings("server_url" to args.getString("url")!!, "api_key" to key)

    /** The provider only answers holders of MANAGE_DOCUMENTS, which the system's picker is. */
    private fun <T> asPicker(body: () -> T): T {
        instrumentation.uiAutomation.adoptShellPermissionIdentity("android.permission.MANAGE_DOCUMENTS")
        try {
            return body()
        } finally {
            instrumentation.uiAutomation.dropShellPermissionIdentity()
        }
    }

    private fun rows(uri: Uri): List<Map<String, String>> = context.contentResolver.query(uri, null, null, null, null)!!.use { c: Cursor ->
        buildList {
            while (c.moveToNext()) add((0 until c.columnCount).associate { c.getColumnName(it) to (c.getString(it) ?: "") })
        }
    }

    private fun children(id: String) = rows(DocumentsContract.buildChildDocumentsUri(authority, id))

    @Test
    fun albumsAreFoldersAndTheFileHandedOverIsTheServersFile() = asPicker {
        val root = rows(DocumentsContract.buildRootsUri(authority)).single()
        assertEquals("Stillferry", root["title"])
        val albums = children(root[DocumentsContract.Root.COLUMN_DOCUMENT_ID]!!)
        val album = albums.first { it[Document.COLUMN_DISPLAY_NAME] == args.getString("album") }
        assertEquals(Document.MIME_TYPE_DIR, album[Document.COLUMN_MIME_TYPE])
        val files = children(album[Document.COLUMN_DOCUMENT_ID]!!)
        val wanted = files.first { it[Document.COLUMN_DISPLAY_NAME] == args.getString("file") }
        val uri = DocumentsContract.buildDocumentUri(authority, wanted[Document.COLUMN_DOCUMENT_ID])
        val bytes = context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }
        val sha1 = MessageDigest.getInstance("SHA-1").digest(bytes).joinToString("") { "%02x".format(it) }
        assertEquals(args.getString("sha1"), sha1)
        assertEquals(wanted[Document.COLUMN_SIZE]!!.toLong(), bytes.size.toLong())
        val thumbnail = DocumentsContract.getDocumentThumbnail(context.contentResolver, uri, android.graphics.Point(256, 256), null)
        assertTrue(thumbnail != null && thumbnail.width > 0)
        // Nothing the picker is told holds the key.
        val told = (listOf(root) + albums + files).joinToString { it.values.joinToString() }
        assertFalse(told.contains(key))
        assertFalse(uri.toString().contains(key))
    }

    @Test
    fun switchedOffOrSignedOutThereIsNothingToSee() = asPicker {
        settings("server_url" to args.getString("url")!!, "api_key" to key, "attach_off" to "1")
        assertTrue(rows(DocumentsContract.buildRootsUri(authority)).isEmpty())
        settings()
        assertTrue(rows(DocumentsContract.buildRootsUri(authority)).isEmpty())
    }

    @Test
    fun aCertificateThatWasNotAcceptedIsRefused() = asPicker {
        val secure = args.getString("httpsUrl") ?: return@asPicker
        settings("server_url" to secure, "api_key" to key, "cert_sha256" to "00".repeat(32))
        assertTrue(children("root").isEmpty())
        settings("server_url" to secure, "api_key" to key, "cert_sha256" to args.getString("pin")!!)
        assertTrue(children("root").isNotEmpty())
    }

    private fun error(id: String): String =
        context.contentResolver.query(DocumentsContract.buildChildDocumentsUri(authority, id), null, null, null, null)!!
            .use { it.extras.getString(DocumentsContract.EXTRA_ERROR) ?: "" }

    @Test
    fun onANetworkNeverNamedPlainHttpGetsNoKey() = asPicker {
        settings("server_url" to args.getString("url")!!, "api_key" to key, named = false)
        val said = error("root")
        assertTrue(said, said.contains("home network"))
        assertTrue(children("root").isEmpty())
    }

    @Test
    fun aRefusedKeyIsNotCalledAnUnreachableServer() = asPicker {
        settings("server_url" to args.getString("url")!!, "api_key" to "not-the-key")
        val said = error("root")
        assertTrue(said, said.contains("refused your key"))
        assertFalse(said, said.contains("not reachable"))
    }

    /** A shell command, finished before this returns. */
    private fun shell(command: String) =
        android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command))
            .use { it.readBytes() }

    private fun metered(on: Boolean) {
        // Without Wi-Fi the emulator is left on its mobile network, which is metered.
        shell(if (on) "svc wifi disable" else "svc wifi enable")
        val network = context.getSystemService(android.net.ConnectivityManager::class.java)
        // "Metered" is also the answer with no network at all, so the new one has to be there.
        val wanted = if (on) NetworkCapabilities.TRANSPORT_CELLULAR else NetworkCapabilities.TRANSPORT_WIFI
        fun there() = network.getNetworkCapabilities(network.activeNetwork)?.hasTransport(wanted) == true
        repeat(300) { if (!there()) Thread.sleep(100) }
        assertTrue("the network did not change", there())
    }

    @Test
    fun withWifiOnlyNoOriginalComesOverMobileData() {
        metered(true)
        // The mobile network counts as named too, so that only "Wi-Fi only" stands in the way.
        connect()
        try {
            asPicker {
                java.io.File(context.cacheDir, "attach").deleteRecursively()
                val album = children("root").first { it[Document.COLUMN_DISPLAY_NAME] == args.getString("album") }
                val wanted = children(album[Document.COLUMN_DOCUMENT_ID]!!)
                    .first { it[Document.COLUMN_DISPLAY_NAME] == args.getString("file") }
                val uri = DocumentsContract.buildDocumentUri(authority, wanted[Document.COLUMN_DOCUMENT_ID])
                val refused = runCatching { context.contentResolver.openInputStream(uri)!!.use { it.readBytes() } }
                assertTrue("downloaded over a metered network", refused.isFailure)
                settings("server_url" to args.getString("url")!!, "api_key" to key, "wifi_only" to "0")
                assertTrue(context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }.isNotEmpty())
            }
        } finally {
            metered(false)
        }
    }

    @Test
    fun onlyTheSystemPickerMayBrowse() {
        val provider = context.packageManager.resolveContentProvider(authority, 0)!!
        assertEquals("android.permission.MANAGE_DOCUMENTS", provider.readPermission)
        assertEquals("android.permission.MANAGE_DOCUMENTS", provider.writePermission)
        assertTrue(provider.grantUriPermissions)
    }
}
