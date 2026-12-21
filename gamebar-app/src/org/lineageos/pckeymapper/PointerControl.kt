package org.lineageos.pckeymapper

import org.dessert86.gamebar.helper.PrivilegedPort

/**
 * What aiming needs from the pointer: raw mouse movement (no acceleration).
 * The state belongs to the display, not to the app: it stays until set back, even when the app dies. So
 * [restore] runs whenever the aim ends, and [reset] puts the display back when the service starts or stops,
 * whatever this object remembers.
 */
class PointerControl(private val port: PrivilegedPort, private val hider: PointerHider? = null) {
    private var capturedDisplay: Int? = null

    val isCaptured: Boolean get() = capturedDisplay != null

    /** Captured, and the pointer already hidden: the service may take the mouse now. */
    val isReady: Boolean get() = isCaptured && (hider?.isReady ?: true)

    /** Asking again for the same display changes nothing. */
    fun capture(displayId: Int) {
        if (capturedDisplay == displayId) return
        restore()
        capturedDisplay = displayId
        apply(displayId, isCaptured = true)
    }

    fun restore() {
        val displayId = capturedDisplay ?: return
        capturedDisplay = null
        apply(displayId, isCaptured = false)
    }

    /** The cursor and the normal mouse speed back on [displayId], also when an earlier run of the app left them off. */
    fun reset(displayId: Int) {
        capturedDisplay = null
        apply(displayId, isCaptured = false)
    }

    private fun apply(displayId: Int, isCaptured: Boolean) {
        port.setMouseScaling(!isCaptured, displayId)
        if (isCaptured) hider?.hide() else hider?.show()
    }
}
