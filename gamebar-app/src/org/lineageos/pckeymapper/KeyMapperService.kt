package org.lineageos.pckeymapper

import android.accessibilityservice.AccessibilityService
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.accessibility.AccessibilityEvent

/**
 * The way keys and the mouse reach the app while the game keeps the focus. The system hands every key to
 * [onKeyEvent] first (true keeps it from the game), and, while the aim is on, every mouse event to
 * [onMotionEvent] instead of the game (the sources asked for are not sent on). Gamepad buttons are key events
 * (source gamepad) and come through [onKeyEvent] like the keyboard; the gamepad sticks, triggers and hat are
 * generic motion events of SOURCE_JOYSTICK and come through [onMotionEvent] while they are asked for.
 */
class KeyMapperService : AccessibilityService() {
    private var session: SessionController? = null

    override fun onServiceConnected() {
        instance = this
        session = SessionController(this).also { it.start() }
        pendingEditorPackage?.let { requestEditor(it) }
        pendingEditorPackage = null
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        session?.onWindowEvent()
    }

    // A failure here must never hold back the keyboard: the key then goes to the game as usual.
    override fun onKeyEvent(event: KeyEvent): Boolean =
        probe?.invoke(event) == true || runCatching { session?.onKeyEvent(event) }.getOrNull() ?: false

    override fun onMotionEvent(event: MotionEvent) {
        probe?.let { it(event); return }
        runCatching { session?.onMotionEvent(event) }
    }

    override fun onInterrupt() = Unit

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        stopSession()
        return super.onUnbind(intent)
    }

    // The system does not always unbind before it destroys the service.
    override fun onDestroy() {
        stopSession()
        super.onDestroy()
    }

    private fun stopSession() {
        session?.stop()
        session = null
        instance = null
    }

    /**
     * Asks the system to keep the mouse and/or the gamepad sticks from the game (and send them here), or to give
     * them back. [sources] is a mask of InputDevice.SOURCE_MOUSE, SOURCE_MOUSE_RELATIVE and SOURCE_JOYSTICK, 0 for
     * none. False when the service is not connected (nothing was changed).
     */
    fun setMotionSources(sources: Int): Boolean {
        val info = serviceInfo ?: return false
        info.motionEventSources = sources
        serviceInfo = info
        return true
    }

    fun requestEditor(packageName: String) {
        session?.requestEditor(packageName)
    }

    companion object {
        /** Temporary, for ProbeActivity: sees every event first; true takes a key. */
        @Volatile
        var probe: ((android.view.InputEvent) -> Boolean)? = null

        @Volatile
        var instance: KeyMapperService? = null
            private set

        // An editor asked for before the service was running opens when it connects.
        @Volatile
        private var pendingEditorPackage: String? = null

        fun requestEditorOnStart(packageName: String) {
            pendingEditorPackage = packageName
        }
    }
}
