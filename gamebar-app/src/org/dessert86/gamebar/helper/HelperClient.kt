package org.dessert86.gamebar.helper

import android.content.Context
import android.graphics.Rect
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.os.Handler
import android.os.Looper
import android.os.Parcel
import android.os.Process
import android.util.Log
import android.view.MotionEvent
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.LinkedBlockingQueue
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.dessert86.gamebar.core.FocusedTask
import org.dessert86.gamebar.core.HelperProtocol
import org.dessert86.gamebar.core.Reply
import org.dessert86.gamebar.core.Request
import org.lineageos.pckeymapper.GameWindow
import org.lineageos.pckeymapper.core.TouchAction
import org.lineageos.pckeymapper.core.TouchPoint

enum class HelperState { MISSING, CONNECTED, OLD_VERSION }

/** The app's end of the helper's socket. Its own threads do the reading and writing; callbacks run on the main thread. */
class HelperClient private constructor() : PrivilegedPort {
    private val main = Handler(Looper.getMainLooper())
    private val outbox = LinkedBlockingQueue<Request>()
    private val waiting = ArrayDeque<() -> Unit>() // main thread only
    private val listeners = CopyOnWriteArraySet<() -> Unit>()
    private val mutableState = MutableStateFlow(HelperState.MISSING)

    val state: StateFlow<HelperState> get() = mutableState

    @Volatile
    override var focused: GameWindow? = null
        private set

    init {
        Thread(::connectForever, "helper-client").apply { isDaemon = true }.start()
    }

    /** [listener] runs on the main thread when the helper comes or goes. */
    fun addListener(listener: () -> Unit) { listeners += listener }
    fun removeListener(listener: () -> Unit) { listeners -= listener }

    fun send(request: Request) {
        if (state.value == HelperState.CONNECTED) outbox.put(request)
    }

    override fun touch(action: TouchAction, pointerId: Int, points: List<TouchPoint>, displayId: Int) =
        send(Request.Touch(action, pointerId, points, displayId))

    override fun forwardMouse(event: MotionEvent) {
        val parcel = Parcel.obtain()
        event.writeToParcel(parcel, 0)
        send(Request.ForwardMouse(parcel.marshall()))
        parcel.recycle()
    }

    override fun setMouseScaling(isEnabled: Boolean, displayId: Int) = send(Request.MouseScaling(isEnabled, displayId))
    override fun setServiceOn(isOn: Boolean) = send(Request.SetService(isOn))

    override fun refreshFocus(onResult: () -> Unit) {
        if (state.value != HelperState.CONNECTED) return onResult()
        waiting += onResult
        if (waiting.size == 1) send(Request.QueryFocus)
    }

    private fun connectForever() {
        while (true) {
            runCatching { LocalSocket().use(::talk) }
            Thread.sleep(RETRY_MS)
        }
    }

    private fun talk(socket: LocalSocket) {
        socket.connect(LocalSocketAddress(HelperProtocol.SOCKET))
        // Any app could have taken the name: only Android's shell user is the helper.
        if (socket.peerCredentials.uid != Process.SHELL_UID) return Log.w(TAG, "not the helper: uid ${socket.peerCredentials.uid}").let {}
        HelperProtocol.write(socket.outputStream, Request.Hello(HelperProtocol.VERSION))
        val input = socket.inputStream.buffered()
        val welcome = HelperProtocol.readReply(input) as? Reply.Welcome ?: return
        if (welcome.version != HelperProtocol.VERSION) {
            mutableState.value = HelperState.OLD_VERSION
            return notifyListeners()
        }
        outbox.clear()
        val writer = Thread({ writeAll(socket) }, "helper-writer").apply { isDaemon = true; start() }
        mutableState.value = HelperState.CONNECTED
        notifyListeners()
        try {
            while (true) onReply(HelperProtocol.readReply(input) ?: break)
        } finally {
            mutableState.value = HelperState.MISSING
            focused = null
            writer.interrupt()
            main.post(::finishWaiting)
            notifyListeners()
        }
    }

    private fun writeAll(socket: LocalSocket) {
        try {
            while (true) HelperProtocol.write(socket.outputStream, outbox.take())
        } catch (e: Exception) {
            runCatching { socket.shutdownInput() }
        }
    }

    private fun onReply(reply: Reply) {
        if (reply !is Reply.Focus) return
        focused = reply.task?.let(::windowOf)
        main.post(::finishWaiting)
    }

    private fun finishWaiting() {
        val ready = waiting.toList()
        waiting.clear()
        ready.forEach { it() }
    }

    private fun notifyListeners() {
        main.post { listeners.forEach { it() } }
    }

    private fun windowOf(task: FocusedTask) =
        GameWindow(task.packageName, task.taskId, task.displayId, Rect(task.left, task.top, task.right, task.bottom))

    companion object {
        private const val TAG = "GameBar"
        private const val RETRY_MS = 2000L

        @Volatile
        private var instance: HelperClient? = null

        @Suppress("UNUSED_PARAMETER")
        fun get(context: Context): HelperClient =
            instance ?: synchronized(this) { instance ?: HelperClient().also { instance = it } }
    }
}
