package dev.exalt24.stillferry

import android.app.job.JobScheduler
import android.content.Intent
import android.net.NetworkCapabilities
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.exalt24.stillferry_media.Backlog
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * What the long run's job asks of the network. A request with the usual NOT_VPN capability is never
 * met while a VPN carries the phone's traffic, which is how many people reach a home server.
 */
@RunWith(AndroidJUnit4::class)
class BacklogNetworkTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    private fun shell(command: String) =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command))
            .use { it.readBytes() }

    @Test
    fun theLongRunMayUseAVpn() {
        assumeTrue(Build.VERSION.SDK_INT >= 34)
        // With no network the job waits, so it can be read before it starts.
        shell("svc wifi disable")
        shell("svc data disable")
        val activity = instrumentation.startActivitySync(
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        try {
            Thread.sleep(1500)
            instrumentation.runOnMainSync { assertTrue(Backlog.start(context, false)) }
            val job = context.getSystemService(JobScheduler::class.java).getPendingJob(4212)
            assertNotNull(job)
            assertFalse(job!!.requiredNetwork!!.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN))
        } finally {
            instrumentation.runOnMainSync { Backlog.stop(context) }
            activity.finish()
            shell("svc wifi enable")
            shell("svc data enable")
        }
    }
}
