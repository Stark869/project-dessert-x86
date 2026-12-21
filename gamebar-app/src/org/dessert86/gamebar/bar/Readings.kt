package org.dessert86.gamebar.bar

import android.content.Context
import android.os.Handler
import android.os.Looper
import de.dessertbar.monitor.MonitorBridge
import java.util.concurrent.Executors

/** Samples DessertBar's monitor on a thread of its own, only between start and stop; [onSample] runs on the main thread. */
class Readings(context: Context, private val onSample: (Array<String>) -> Unit) {
    private val monitor = MonitorBridge(context)
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var isRunning = false
    private var isBusy = false
    private var intervalMs = 3000L
    private var useRoot = false

    private val tick = object : Runnable {
        override fun run() {
            if (!isRunning) return
            if (!isBusy) {
                isBusy = true
                val root = useRoot
                worker.execute {
                    val values = runCatching { monitor.sample(root) }.getOrNull()
                    main.post {
                        isBusy = false
                        if (isRunning && values != null) onSample(values)
                    }
                }
            }
            main.postDelayed(this, intervalMs)
        }
    }

    fun start(intervalSeconds: Int, root: Boolean) {
        intervalMs = intervalSeconds * 1000L
        useRoot = root
        if (isRunning) return
        isRunning = true
        main.post(tick)
    }

    fun stop() {
        if (!isRunning) return
        isRunning = false
        main.removeCallbacks(tick)
        worker.execute { monitor.reset() }
    }

    fun shutdown() {
        stop()
        worker.shutdown()
    }
}
