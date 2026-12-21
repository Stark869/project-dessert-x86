package org.dessert86.gamebar.bar

import android.accessibilityservice.AccessibilityService
import android.os.Handler
import android.os.Looper

/** Android's own screenshot, with the bar out of the picture: hidden first, shown again a second later. */
class ScreenshotAction(private val service: AccessibilityService, private val setBarHidden: (Boolean) -> Unit) {
    private val main = Handler(Looper.getMainLooper())

    var isRunning = false
        private set

    fun take() {
        if (isRunning) return
        isRunning = true
        setBarHidden(true)
        main.postDelayed({
            service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_TAKE_SCREENSHOT)
            main.postDelayed({
                isRunning = false
                setBarHidden(false)
            }, SHOW_AGAIN_MS)
        }, HIDE_MS)
    }

    private companion object {
        /** Long enough for the composer to drop the bar's window from the next frames. */
        const val HIDE_MS = 150L
        const val SHOW_AGAIN_MS = 1000L
    }
}
