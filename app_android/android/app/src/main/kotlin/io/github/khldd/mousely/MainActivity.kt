package io.github.khldd.mousely

import android.content.Context
import android.graphics.Rect
import android.os.Build
import android.net.wifi.WifiManager
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var latencyLock: WifiManager.WifiLock? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        preferFastestRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        acquireLatencyLock()
    }

    override fun onPause() {
        releaseLatencyLock()
        super.onPause()
    }

    /**
     * Wi-Fi power saving lets the phone's radio doze between beacons and
     * deliver small packets in bunches, which is what makes a remote mouse
     * stutter. A low-latency lock keeps the radio awake. Android only honours
     * it while the app is in front with the screen on, and it is released
     * whenever the app goes to the background.
     */
    private fun acquireLatencyLock() {
        if (latencyLock?.isHeld == true) return
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            ?: return
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            WifiManager.WIFI_MODE_FULL_LOW_LATENCY
        } else {
            @Suppress("DEPRECATION")
            WifiManager.WIFI_MODE_FULL_HIGH_PERF
        }
        latencyLock = try {
            wifi.createWifiLock(mode, "mousely-latency").apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: RuntimeException) {
            null
        }
    }

    private fun releaseLatencyLock() {
        latencyLock?.let { if (it.isHeld) it.release() }
        latencyLock = null
    }

    /**
     * Touches are sampled once per display frame. Many phones run apps at
     * 60 Hz unless they ask for more, so ask for the fastest mode at the
     * current resolution.
     */
    private fun preferFastestRefreshRate() {
        val win = window ?: return
        @Suppress("DEPRECATION")
        val display = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) this.display
            else win.windowManager.defaultDisplay) ?: return
        val current = display.mode
        val best = display.supportedModes
            .filter {
                it.physicalWidth == current.physicalWidth &&
                    it.physicalHeight == current.physicalHeight
            }
            .maxByOrNull { it.refreshRate } ?: return
        if (best.modeId == current.modeId) return
        val attrs = win.attributes
        attrs.preferredDisplayModeId = best.modeId
        win.attributes = attrs
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Many Wi-Fi drivers drop broadcast datagrams to save power unless an
        // app holds a multicast lock, which would hide the PC's discovery
        // beacon. Held only while the app is looking for PCs.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mousely/net")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquireMulticastLock" -> {
                        acquireLock()
                        result.success(null)
                    }
                    "releaseMulticastLock" -> {
                        releaseLock()
                        result.success(null)
                    }
                    "excludeGestures" -> {
                        excludeGestures(call.argument<Double>("left"),
                            call.argument<Double>("top"),
                            call.argument<Double>("right"),
                            call.argument<Double>("bottom"))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Keeps Android's edge swipes (back, and on some phones the app switcher)
     * from stealing touches that start at the edge of the trackpad. Android
     * caps how much of each edge an app may claim; anything beyond that is
     * simply ignored by the system.
     */
    private fun excludeGestures(left: Double?, top: Double?, right: Double?, bottom: Double?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val view = window?.decorView ?: return
        view.systemGestureExclusionRects =
            if (left == null || top == null || right == null || bottom == null) {
                emptyList()
            } else {
                listOf(Rect(left.toInt(), top.toInt(), right.toInt(), bottom.toInt()))
            }
    }

    private fun acquireLock() {
        if (multicastLock?.isHeld == true) return
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            ?: return
        multicastLock = wifi.createMulticastLock("mousely-discovery").apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun releaseLock() {
        multicastLock?.let { if (it.isHeld) it.release() }
        multicastLock = null
    }

    override fun onDestroy() {
        releaseLock()
        releaseLatencyLock()
        super.onDestroy()
    }
}
