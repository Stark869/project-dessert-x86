package org.dessert86.gamebar.core

import org.lineageos.pckeymapper.core.TouchAction

/** Remembers the fingers that are down, so they can be cancelled when the app that pressed them goes away. */
class FingerGuard {
    private var open: Request.Touch? = null

    fun onTouch(touch: Request.Touch) {
        val down = touch.points.filterNot { touch.action == TouchAction.UP && it.id == touch.pointerId }
        open = if (down.isEmpty()) null else touch.copy(action = TouchAction.MOVE, pointerId = down.first().id, points = down)
    }

    /** The fingers still down, once; null when there are none. */
    fun cancel(): Request.Touch? = open.also { open = null }
}
