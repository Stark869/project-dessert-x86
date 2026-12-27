package org.lineageos.pckeymapper.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class EngineTest {
    private val frames = mutableListOf<TouchFrame>()
    private val profile = Profile(
        "com.example.game", "Game",
        schemes = listOf(
            Scheme(
                controls = listOf(
                    TapControl("tap-1", 0.5f, 0.5f, binding = Binding.Key(KeyCodes.Q)),
                    JoystickControl(
                        "joystick-1", 0.2f, 0.7f,
                        up = Binding.Key(KeyCodes.W), left = Binding.Key(KeyCodes.A),
                        down = Binding.Key(KeyCodes.S), right = Binding.Key(KeyCodes.D),
                    ),
                ),
            ),
        ),
    )
    private val engine = KeyMapEngine(profile, { 0L }, { frames += it }) {}.apply { setWindow(WindowSize(1920f, 1280f)) }

    @Test fun tapPressAndRelease() {
        engine.onKey(KeyCodes.Q, true)
        engine.onKey(KeyCodes.Q, false)
        assertEquals(listOf(TouchAction.DOWN, TouchAction.UP), frames.map { it.action })
        assertEquals(frames[0].pointerId, frames[1].pointerId)
        assertEquals(0.5f, frames[0].pointers.single().x)
        assertEquals(0.5f, frames[0].pointers.single().y)
    }

    @Test fun joystickAndTapTogether() {
        engine.onKey(KeyCodes.W, true)
        engine.onKey(KeyCodes.Q, true)
        val last = frames.last()
        assertEquals(2, last.pointers.size)
        assertNotEquals(last.pointers[0].id, last.pointers[1].id)
        assertTrue(last.pointers.minOf { it.y } < 0.7f)
    }

    @Test fun releaseAllLiftsEveryFinger() {
        engine.onKey(KeyCodes.W, true)
        engine.onKey(KeyCodes.Q, true)
        engine.releaseAll()
        assertEquals(TouchAction.UP, frames.last().action)
        assertEquals(1, frames.last().pointers.size)
        assertTrue(!engine.hasFingersDown)
    }

    @Test fun profileRoundTrip() {
        assertEquals(profile, ProfileCodec.decode(ProfileCodec.encode(profile)))
    }
}
