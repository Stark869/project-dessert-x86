package org.lineageos.pckeymapper

import android.graphics.PointF
import android.graphics.Rect
import org.dessert86.gamebar.helper.PrivilegedPort

/** The app window that has the focus: who it is and where it is on the screen. */
data class GameWindow(val packageName: String, val taskId: Int, val displayId: Int, val bounds: Rect) {
    /** A place given as fractions of the window, as a point on the screen. */
    fun place(fx: Float, fy: Float) = PointF(bounds.left + fx * bounds.width(), bounds.top + fy * bounds.height())
}

class GameWindowTracker(private val port: PrivilegedPort) {
    /** The focused app window, or null when the focus is on the desktop, the launcher or this app. */
    fun findFocused(): GameWindow? = port.focused
}
