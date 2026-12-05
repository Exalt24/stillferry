package dev.exalt24.stillferry

import android.content.pm.ApplicationInfo
import android.os.Bundle
import android.os.StrictMode
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Debug builds log every disk read and network call made on the main thread, with the stack that made it.
        // This is how the main thread block in docs/anr-drill.md was pointed at its exact line.
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            StrictMode.setThreadPolicy(
                StrictMode.ThreadPolicy.Builder().detectDiskReads().detectDiskWrites().detectNetwork().penaltyLog().build()
            )
        }
        super.onCreate(savedInstanceState)
    }
}
