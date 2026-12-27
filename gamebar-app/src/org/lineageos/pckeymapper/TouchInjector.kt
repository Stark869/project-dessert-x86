package org.lineageos.pckeymapper

import android.view.MotionEvent
import org.dessert86.gamebar.helper.PrivilegedPort
import org.lineageos.pckeymapper.core.TouchFrame
import org.lineageos.pckeymapper.core.TouchPoint

/**
 * Hands the touch frames of the engine to the helper, which injects them as ordinary fingers with the ids the engine chose. The helper
 * also remembers the fingers that are down and cancels them when this app goes away.
 */
class TouchInjector(private val port: PrivilegedPort) {
    /** [window] is the game window now; the frame's points are fractions of it. */
    fun inject(frame: TouchFrame, window: GameWindow) {
        val points = frame.pointers.map {
            val place = window.place(it.x, it.y)
            TouchPoint(it.id, place.x, place.y)
        }
        port.touch(frame.action, frame.pointerId, points, window.displayId)
    }

    /** A mouse event the service took, handed on to the game as it was. */
    fun forward(event: MotionEvent) = port.forwardMouse(event)
}
