package org.lineageos.pckeymapper

import android.accessibilityservice.AccessibilityService
import android.graphics.PixelFormat
import android.os.Handler
import android.os.Looper
import android.view.PointerIcon
import android.view.View
import android.view.WindowManager

/**
 * Hides the mouse pointer while aiming (Project Dessert x86; CapivaOS changes Android for this instead). A see-through window over the
 * screen sets an empty pointer icon on the first mouse movement, then lets every touch through; the icon stays while the service has
 * the mouse, because nothing else gets to set one. Tested on the Latitude 7320 (HANDOFF 2026-12-21). [onReady] runs once the icon is
 * set, or after a short wait when the mouse does not move.
 */
class PointerHider(private val service: AccessibilityService, private val onReady: () -> Unit) {
    private val windows = service.getSystemService(WindowManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val timeout = Runnable { becomeReady() }
    private var cover: View? = null
    private var params: WindowManager.LayoutParams? = null

    var isReady = false
        private set

    fun hide() {
        if (cover != null) return
        isReady = false
        val view = View(service).apply {
            pointerIcon = PointerIcon.getSystemIcon(service, PointerIcon.TYPE_NULL)
            setOnHoverListener { _, _ -> becomeReady(); false }
        }
        val next = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply { title = "Dessert Game Bar pointer" }
        if (runCatching { windows.addView(view, next) }.isFailure) return becomeReadyWithout()
        cover = view
        params = next
        main.postDelayed(timeout, WAIT_MS)
    }

    private fun becomeReady() {
        val view = cover ?: return
        val p = params ?: return
        if (isReady) return
        main.removeCallbacks(timeout)
        p.flags = p.flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        runCatching { windows.updateViewLayout(view, p) }
        isReady = true
        onReady()
    }

    private fun becomeReadyWithout() {
        isReady = true
        onReady()
    }

    fun show() {
        main.removeCallbacks(timeout)
        cover?.let { runCatching { windows.removeView(it) } }
        cover = null
        params = null
        isReady = false
    }

    private companion object {
        const val WAIT_MS = 300L
    }
}
