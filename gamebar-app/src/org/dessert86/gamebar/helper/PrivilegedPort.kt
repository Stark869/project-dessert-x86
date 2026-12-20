package org.dessert86.gamebar.helper

import android.view.MotionEvent
import org.lineageos.pckeymapper.GameWindow
import org.lineageos.pckeymapper.core.TouchAction
import org.lineageos.pckeymapper.core.TouchPoint

/** What the app needs from Android beyond a normal app's rights. The helper process does it (HelperClient). */
interface PrivilegedPort {
    /** The focused app's window as last reported, or null on the desktop, the launcher, Settings and this app. */
    val focused: GameWindow?

    /** [points] are screen pixels. */
    fun touch(action: TouchAction, pointerId: Int, points: List<TouchPoint>, displayId: Int)
    fun forwardMouse(event: MotionEvent)
    fun setMouseScaling(isEnabled: Boolean, displayId: Int)
    fun setServiceOn(isOn: Boolean)

    /** Asks for the focused window again; [onResult] runs on the main thread. */
    fun refreshFocus(onResult: () -> Unit)
}

/** No helper: nothing happens. */
object NoPrivileges : PrivilegedPort {
    override val focused: GameWindow? = null
    override fun touch(action: TouchAction, pointerId: Int, points: List<TouchPoint>, displayId: Int) = Unit
    override fun forwardMouse(event: MotionEvent) = Unit
    override fun setMouseScaling(isEnabled: Boolean, displayId: Int) = Unit
    override fun setServiceOn(isOn: Boolean) = Unit
    override fun refreshFocus(onResult: () -> Unit) = Unit
}
