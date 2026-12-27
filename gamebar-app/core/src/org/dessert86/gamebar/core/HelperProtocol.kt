package org.dessert86.gamebar.core

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import org.lineageos.pckeymapper.core.PointerPool
import org.lineageos.pckeymapper.core.TouchAction
import org.lineageos.pckeymapper.core.TouchPoint

/** The focused app's task and its window in screen pixels. */
data class FocusedTask(
    val packageName: String, val taskId: Int, val displayId: Int,
    val left: Int, val top: Int, val right: Int, val bottom: Int,
)

/** Everything the app may ask of the helper. There is nothing else. */
sealed interface Request {
    data class Hello(val version: Int) : Request

    /** [points] are screen pixels, every finger down at that moment (the one that goes up included). */
    data class Touch(val action: TouchAction, val pointerId: Int, val points: List<TouchPoint>, val displayId: Int) : Request
    class ForwardMouse(val event: ByteArray) : Request
    data class MouseScaling(val enabled: Boolean, val displayId: Int) : Request
    data object QueryFocus : Request
    data class SetService(val on: Boolean) : Request
}

sealed interface Reply {
    data class Welcome(val version: Int) : Reply
    data class Focus(val task: FocusedTask?) : Reply

    /** The helper could not find out: the app looks for itself. */
    data object FocusFailed : Reply
}

/** Frames on the socket: u16 length, u8 type, fields. Reading returns null on anything that is not a whole, valid message. */
object HelperProtocol {
    const val VERSION = 1
    const val MAX_FRAME = 8192
    const val SOCKET = "dessert86.gamebar"

    private const val HELLO = 1
    private const val TOUCH = 2
    private const val MOUSE = 3
    private const val SCALING = 4
    private const val QUERY = 5
    private const val SERVICE = 6
    private const val WELCOME = 101
    private const val FOCUS = 102
    private const val FOCUS_FAILED = 103

    fun write(out: OutputStream, message: Any) {
        val body = ByteArrayOutputStream()
        val type = DataOutputStream(body).encode(message)
        require(body.size() < MAX_FRAME) { "message too long" }
        val frame = ByteArrayOutputStream(body.size() + 3)
        DataOutputStream(frame).apply { writeShort(body.size() + 1); writeByte(type); body.writeTo(this) }
        out.write(frame.toByteArray())
        out.flush()
    }

    private fun DataOutputStream.encode(message: Any): Int = when (message) {
        is Request.Hello -> HELLO.also { writeInt(message.version) }
        is Request.Touch -> TOUCH.also {
            writeByte(message.action.ordinal); writeByte(message.pointerId); writeInt(message.displayId); writeByte(message.points.size)
            message.points.forEach { writeByte(it.id); writeFloat(it.x); writeFloat(it.y) }
        }
        is Request.ForwardMouse -> MOUSE.also { write(message.event) }
        is Request.MouseScaling -> SCALING.also { writeBoolean(message.enabled); writeInt(message.displayId) }
        is Request.QueryFocus -> QUERY
        is Request.SetService -> SERVICE.also { writeBoolean(message.on) }
        is Reply.Welcome -> WELCOME.also { writeInt(message.version) }
        is Reply.Focus -> FOCUS.also {
            val task = message.task
            writeBoolean(task != null)
            if (task != null) {
                writeUTF(task.packageName)
                listOf(task.taskId, task.displayId, task.left, task.top, task.right, task.bottom).forEach(::writeInt)
            }
        }
        is Reply.FocusFailed -> FOCUS_FAILED
        else -> throw IllegalArgumentException("not a message: ${message.javaClass}")
    }

    fun readRequest(input: InputStream): Request? = read(input) { type ->
        when (type) {
            HELLO -> Request.Hello(readInt())
            TOUCH -> readTouch()
            MOUSE -> Request.ForwardMouse(readBytes())
            SCALING -> Request.MouseScaling(readBoolean(), readInt())
            QUERY -> Request.QueryFocus
            SERVICE -> Request.SetService(readBoolean())
            else -> null
        }
    }

    fun readReply(input: InputStream): Reply? = read(input) { type ->
        when (type) {
            WELCOME -> Reply.Welcome(readInt())
            FOCUS -> Reply.Focus(
                if (readBoolean()) FocusedTask(readUTF(), readInt(), readInt(), readInt(), readInt(), readInt(), readInt()) else null,
            )
            FOCUS_FAILED -> Reply.FocusFailed
            else -> null
        }
    }

    private fun DataInputStream.readTouch(): Request? {
        val action = TouchAction.entries.getOrNull(readUnsignedByte()) ?: return null
        val pointerId = readUnsignedByte()
        val displayId = readInt()
        val count = readUnsignedByte()
        if (count !in 1..PointerPool.MAX_FINGERS) return null
        val points = List(count) { TouchPoint(readUnsignedByte(), readFloat(), readFloat()) }
        val isValid = points.any { it.id == pointerId } && points.map { it.id }.toSet().size == count &&
            points.all { it.x.isFinite() && it.y.isFinite() && it.id < 32 }
        return if (isValid) Request.Touch(action, pointerId, points, displayId) else null
    }

    private fun <T> read(input: InputStream, decode: DataInputStream.(Int) -> T?): T? = try {
        val stream = DataInputStream(input)
        val length = stream.readUnsignedShort()
        if (length !in 1..MAX_FRAME) {
            null
        } else {
            val frame = ByteArray(length).also(stream::readFully)
            DataInputStream(ByteArrayInputStream(frame)).run { decode(readUnsignedByte()) }
        }
    } catch (e: IOException) {
        null
    }
}
