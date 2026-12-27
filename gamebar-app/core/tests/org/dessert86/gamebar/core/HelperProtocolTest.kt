package org.dessert86.gamebar.core

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.lineageos.pckeymapper.core.TouchAction
import org.lineageos.pckeymapper.core.TouchPoint

class HelperProtocolTest {
    private fun bytesOf(message: Any) = ByteArrayOutputStream().also { HelperProtocol.write(it, message) }.toByteArray()
    private fun request(message: Request) = HelperProtocol.readRequest(ByteArrayInputStream(bytesOf(message)))
    private fun reply(message: Reply) = HelperProtocol.readReply(ByteArrayInputStream(bytesOf(message)))
    private fun frame(type: Int, body: ByteArray, length: Int = body.size + 1) = ByteArrayOutputStream().also {
        DataOutputStream(it).apply { writeShort(length); writeByte(type); write(body) }
    }.toByteArray()

    @Test fun requestsSurviveTheTrip() {
        val touch = Request.Touch(TouchAction.DOWN, 3, listOf(TouchPoint(0, -5.5f, 10f), TouchPoint(3, 1919f, 0.25f)), 0)
        listOf(Request.Hello(1), touch, Request.MouseScaling(false, 0), Request.QueryFocus, Request.SetService(true))
            .forEach { assertEquals(it, request(it)) }
    }

    @Test fun forwardedMouseKeepsItsBytes() {
        val bytes = ByteArray(300) { it.toByte() }
        assertArrayEquals(bytes, (request(Request.ForwardMouse(bytes)) as Request.ForwardMouse).event)
    }

    @Test fun repliesSurviveTheTrip() {
        listOf(Reply.Welcome(1), Reply.FocusFailed, Reply.Focus(null), Reply.Focus(FocusedTask("com.example.game", 12, 0, 0, 40, 1920, 1280)))
            .forEach { assertEquals(it, reply(it)) }
    }

    @Test fun messagesFollowEachOther() {
        val input = ByteArrayInputStream(bytesOf(Request.Hello(1)) + bytesOf(Request.QueryFocus))
        assertEquals(Request.Hello(1), HelperProtocol.readRequest(input))
        assertEquals(Request.QueryFocus, HelperProtocol.readRequest(input))
        assertNull(HelperProtocol.readRequest(input))
    }

    @Test fun tooLongFrameIsRefused() {
        val body = ByteArray(HelperProtocol.MAX_FRAME + 1)
        assertNull(HelperProtocol.readRequest(ByteArrayInputStream(frame(1, body))))
    }

    @Test fun unknownTypeIsRefused() = assertNull(HelperProtocol.readRequest(ByteArrayInputStream(frame(99, ByteArray(4)))))

    @Test fun cutOffStreamIsRefused() {
        val whole = bytesOf(Request.Touch(TouchAction.MOVE, 0, listOf(TouchPoint(0, 1f, 2f)), 0))
        for (n in 0 until whole.size) assertNull(HelperProtocol.readRequest(ByteArrayInputStream(whole.copyOf(n))))
    }

    @Test fun badTouchIsRefused() {
        // action 7 does not exist; 200 fingers do not either
        assertNull(HelperProtocol.readRequest(ByteArrayInputStream(frame(2, byteArrayOf(7, 0, 0, 0, 0, 0, 0)))))
        assertNull(HelperProtocol.readRequest(ByteArrayInputStream(frame(2, byteArrayOf(0, 0, 0, 0, 0, 0, 200.toByte())))))
    }
}
