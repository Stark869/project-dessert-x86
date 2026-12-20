package org.dessert86.gamebar.helper

import android.os.Looper
import android.os.Process
import android.util.Log
import kotlin.system.exitProcess

/**
 * The helper: a process of its own, started by init as Android's shell user (app_process), which may inject input. It does the few
 * things listed in core's Request for this app, and nothing for anyone else.
 */
object HelperMain {
    const val TAG = "GameBarHelper"

    @JvmStatic
    fun main(args: Array<String>) {
        if (Process.myUid() != Process.SHELL_UID) {
            Log.e(TAG, "refusing to run as uid ${Process.myUid()}: only the shell user")
            exitProcess(1)
        }
        @Suppress("DEPRECATION")
        Looper.prepareMainLooper()
        val server = HelperServer(SystemCalls(), System.getProperty("java.class.path").orEmpty())
        Thread.setDefaultUncaughtExceptionHandler { _, error ->
            Log.e(TAG, "died", error)
            runCatching { server.letGo() }
            exitProcess(2)
        }
        Thread(server::run, "server").start()
        Looper.loop()
    }
}
