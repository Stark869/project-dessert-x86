package org.dessert86.gamebar.helper

import android.content.pm.PackageInfo
import android.net.LocalServerSocket
import android.net.LocalSocket
import android.util.Log
import org.dessert86.gamebar.core.FingerGuard
import org.dessert86.gamebar.core.HelperProtocol
import org.dessert86.gamebar.core.Reply
import org.dessert86.gamebar.core.Request
import org.dessert86.gamebar.core.appIdOf
import org.dessert86.gamebar.core.isOurApp
import org.dessert86.gamebar.core.userOf

/** Serves one client at a time: our own app, signed with the same key as the APK this helper runs from ([ownApk]). */
class HelperServer(private val calls: SystemCalls, private val ownApk: String) {
    private val guard = FingerGuard()
    private var isScalingOff = false

    // The laptop test (ProbeActivity) looks at its own window.
    private val ignored = if (System.getProperty("gamebar.probe") != null) IGNORED - APP else IGNORED

    fun run() {
        val socket = LocalServerSocket(HelperProtocol.SOCKET)
        Log.i(HelperMain.TAG, "listening, protocol ${HelperProtocol.VERSION}")
        while (true) {
            val client = socket.accept()
            runCatching { client.use(::serve) }.onFailure { Log.w(HelperMain.TAG, "client failed", it) }
            letGo()
        }
    }

    private fun serve(client: LocalSocket) {
        val uid = client.peerCredentials.uid
        if (!isAllowed(uid)) return Log.w(HelperMain.TAG, "refused uid $uid").let {}
        Log.i(HelperMain.TAG, "app connected, uid $uid")
        val input = client.inputStream.buffered()
        while (true) {
            val request = HelperProtocol.readRequest(input) ?: return
            runCatching { handle(request, uid)?.let { HelperProtocol.write(client.outputStream, it) } }
                .onFailure { Log.w(HelperMain.TAG, "${request.javaClass.simpleName} failed", it.cause ?: it) }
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

    private fun handle(request: Request, uid: Int): Reply? {
        when (request) {
            is Request.Hello -> return Reply.Welcome(HelperProtocol.VERSION)
            is Request.QueryFocus -> return Reply.Focus(calls.findFocused(ignored))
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

    private companion object {
        const val APP = "org.dessert86.gamebar"
        const val SERVICE = "org.dessert86.gamebar/org.lineageos.pckeymapper.KeyMapperService"
        val IGNORED = setOf(APP, "com.android.systemui", "com.android.settings", "com.android.launcher3")
    }
}
