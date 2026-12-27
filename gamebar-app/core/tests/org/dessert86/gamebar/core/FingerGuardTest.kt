package org.dessert86.gamebar.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.lineageos.pckeymapper.core.TouchAction
import org.lineageos.pckeymapper.core.TouchPoint

class FingerGuardTest {
    private val a = TouchPoint(0, 10f, 20f)
    private val b = TouchPoint(1, 30f, 40f)
    private val guard = FingerGuard()

    @Test fun fingersStillDownAreCancelledOnce() {
        guard.onTouch(Request.Touch(TouchAction.DOWN, 0, listOf(a), 0))
        guard.onTouch(Request.Touch(TouchAction.DOWN, 1, listOf(a, b), 0))
        guard.onTouch(Request.Touch(TouchAction.UP, 0, listOf(a, b), 0))
        assertEquals(listOf(b), guard.cancel()?.points)
        assertNull(guard.cancel())
    }

    @Test fun nothingToCancelAfterTheLastFingerIsUp() {
        guard.onTouch(Request.Touch(TouchAction.DOWN, 0, listOf(a), 0))
        guard.onTouch(Request.Touch(TouchAction.UP, 0, listOf(a), 0))
        assertNull(guard.cancel())
    }

    @Test fun fingersAreLiftedOneByOne() {
        guard.onTouch(Request.Touch(TouchAction.DOWN, 0, listOf(a), 0))
        guard.onTouch(Request.Touch(TouchAction.DOWN, 1, listOf(a, b), 0))
        assertEquals(
            listOf(Request.Touch(TouchAction.UP, 0, listOf(a, b), 0), Request.Touch(TouchAction.UP, 1, listOf(b), 0)),
            guard.lift(),
        )
        assertEquals(emptyList<Request.Touch>(), guard.lift())
    }
}
