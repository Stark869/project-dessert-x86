package org.dessert86.gamebar.helper

import android.content.pm.PackageInfo
import android.net.LocalServerSocket
import android.net.LocalSocket
import android.util.Log
import java.io.IOException
import java.util.concurrent.CopyOnWriteArraySet
import org.dessert86.gamebar.core.FingerGuard
import org.dessert86.gamebar.core.HelperProtocol
import org.dessert86.gamebar.core.Reply
import org.dessert86.gamebar.core.Request
import org.dessert86.gamebar.core.appIdOf
import org.dessert86.gamebar.core.isOurApp
import org.dessert86.gamebar.core.userOf

/**
 * Serves our own app, signed with the same key as the APK this helper runs from ([ownApk]); nobody else. Each user's app has a
 * connection of its own: Android keeps the first user's app process alive when the laptop switches to another user.
 */
class HelperServer(private val calls: SystemCalls, private val ownApk: String) {
    private val sessions = CopyOnWriteArraySet<Session>()

    fun run() {
        // An earlier helper that was killed while the mouse aimed left the mouse speed off.
        runCatching { calls.setMouseScaling(true, 0) }.onFailure { Log.w(HelperMain.TAG, "mouse speed not reset", it.cause ?: it) }
        val socket = LocalServerSocket(HelperProtocol.SOCKET)
        Log.i(HelperMain.TAG, "listening, protocol ${HelperProtocol.VERSION}")
        while (true) {
            val client = socket.accept()
            val uid = runCatching { client.peerCredentials.uid }.getOrDefault(-1)
            if (runCatching { isAllowed(uid) }.getOrDefault(false)) {
                Thread({ serve(client, uid) }, "client-$uid").start()
            } else {
                Log.w(HelperMain.TAG, "refused uid $uid")
                runCatching { client.close() }
            }
        }
    }

    private fun serve(client: LocalSocket, uid: Int) {
        Log.i(HelperMain.TAG, "app connected, uid $uid")
        val session = Session(uid).also(sessions::add)
        try {
            client.use { talk(it, session) }
        } catch (e: IOException) {
            Log.w(HelperMain.TAG, "client failed", e)
        } finally {
            sessions -= session
            session.letGo()
        }
    }

    private fun talk(client: LocalSocket, session: Session) {
        val input = client.inputStream.buffered()
        while (true) {
            val request = HelperProtocol.readRequest(input) ?: return
            val reply = runCatching { session.handle(request) }.getOrElse {
                Log.w(HelperMain.TAG, "${request.javaClass.simpleName} failed", it.cause ?: it)
                if (request is Request.QueryFocus) Reply.FocusFailed else null
            }
            if (reply != null) HelperProtocol.write(client.outputStream, reply)
        }
    }

    private fun isAllowed(uid: Int): Boolean {
        val installed = calls.packageInfo(APP, userOf(uid))
        return isOurApp(uid, installed?.applicationInfo?.uid?.let(::appIdOf), isSameSigner(installed, calls.archiveInfo(ownApk)))
    }

    private fun isSameSigner(a: PackageInfo?, b: PackageInfo?): Boolean {
        val first = a?.signingInfo?.apkContentsSigners?.toSet().orEmpty()
        return first.isNotEmpty() && first == b?.signingInfo?.apkContentsSigners?.toSet()
    }

    /** Every app at once, when the helper itself is about to end. */
    fun letGo() = sessions.forEach { it.letGo() }

    /** One connection and what it holds: the fingers it put down and the mouse speed it turned off. */
    private inner class Session(private val uid: Int) {
        private val guard = FingerGuard()
        private var isScalingOff = false

        fun handle(request: Request): Reply? {
            when (request) {
                is Request.Hello -> return Reply.Welcome(HelperProtocol.VERSION)
                is Request.QueryFocus -> return Reply.Focus(calls.findFocused(IGNORED))
                is Request.Touch -> { guard.onTouch(request); if (!calls.inject(request)) Log.w(HelperMain.TAG, "touch refused") }
                is Request.ForwardMouse -> calls.forwardMouse(request.event)
                is Request.MouseScaling -> { isScalingOff = !request.enabled; calls.setMouseScaling(request.enabled, request.displayId) }
                is Request.SetService -> calls.setServiceOn(SERVICE, userOf(uid), request.on)
            }
            return null
        }

        /** The app went away: no finger stays down and the mouse is as it was. */
        fun letGo() {
            runCatching { guard.cancel()?.let { Log.i(HelperMain.TAG, "cancelled ${it.points.size} finger(s): ${calls.inject(it, isCancel = true)}") } }
            if (isScalingOff) runCatching { calls.setMouseScaling(true, 0) }
            isScalingOff = false
        }
    }

    private companion object {
        const val APP = "org.dessert86.gamebar"
        const val SERVICE = "org.dessert86.gamebar/org.lineageos.pckeymapper.KeyMapperService"
        val IGNORED = setOf(APP, "com.android.systemui", "com.android.launcher3")
    }
}
