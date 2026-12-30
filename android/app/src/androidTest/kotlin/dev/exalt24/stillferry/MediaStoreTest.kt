package dev.exalt24.stillferry

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.exalt24.stillferry_media.KeptStore
import dev.exalt24.stillferry_media.StillferryMediaPlugin
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The media library as each Android version really answers. Needs no server. */
@RunWith(AndroidJUnit4::class)
class MediaStoreTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val resolver = context.contentResolver
    private val made = ArrayList<Uri>()

    @After
    fun cleanUp() {
        for (uri in made) runCatching { resolver.delete(uri, null, null) }
    }

    private fun picture(name: String) {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
            put(MediaStore.MediaColumns.RELATIVE_PATH, "Pictures/StillferryTest/")
        }
        val uri = resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)!!
        made.add(uri)
        resolver.openOutputStream(uri)!!.use { it.write(name.toByteArray()) }
    }

    /** The plugin's own page query, asked the way the scan asks it. */
    @Suppress("UNCHECKED_CAST")
    private fun page(offset: Int, limit: Int): List<Map<String, Any?>> {
        val plugin = StillferryMediaPlugin()
        val field = StillferryMediaPlugin::class.java.getDeclaredField("context")
        field.isAccessible = true
        field.set(plugin, context)
        val method = StillferryMediaPlugin::class.java.getDeclaredMethod("page", Int::class.javaPrimitiveType, Int::class.javaPrimitiveType)
        method.isAccessible = true
        return method.invoke(plugin, offset, limit) as List<Map<String, Any?>>
    }

    @Test
    fun aPageHoldsNoMoreThanWasAskedForAndTheNextOneStartsAfterIt() {
        val permission = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_IMAGES else Manifest.permission.READ_EXTERNAL_STORAGE
        instrumentation.uiAutomation.grantRuntimePermission(context.packageName, permission)
        // Android 10 keeps the row of an uninstalled run's file, and refuses the same name again.
        val run = System.nanoTime()
        repeat(450) { picture("paging-$run-$it.jpg") }
        val first = page(0, 400)
        assertEquals(400, first.size)
        val second = page(400, 400)
        assertTrue("the second page holds ${second.size}", second.size in 50..399)
        val ids = first.map { it["id"] }.toSet()
        assertTrue("a file came twice", second.none { it["id"] in ids })
    }

    @Test
    fun aKeptFileInTheTrashIsSaidToBeThere() {
        assumeTrue(Build.VERSION.SDK_INT >= 30)
        val source = File(context.cacheDir, "trash-test.jpg").apply { writeText("kept then trashed") }
        val store = KeptStore(context)
        val kept = store.publish(source.path, "TrashTest", "trash-test-${System.nanoTime()}.jpg", "image/jpeg", 0)
        val id = kept["id"] as Long
        val uri = ContentUris.withAppendedId(MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), id)
        made.add(uri)
        source.delete()
        assertEquals(1, resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_TRASHED, 1) }, null, null))

        val there = store.stat(id)

        assertTrue("a trashed file reads as present: $there", there == null || there["trashed"] == true)
    }
}
