package org.dessert86.gamebar.helper

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.graphics.Rect
import android.hardware.input.InputManager
import android.os.Parcel
import android.os.SystemClock
import android.util.Log
import android.view.InputDevice
import android.view.InputEvent
import android.view.MotionEvent
import java.io.File
import java.util.concurrent.TimeUnit
import org.dessert86.gamebar.core.FocusedTask
import org.dessert86.gamebar.core.Request
import org.lineageos.pckeymapper.core.TouchAction

/** Android's internal calls, by reflection: they are not in the public SDK. Runs only in the helper process. */
@SuppressLint("PrivateApi", "DiscouragedPrivateApi", "BlockedPrivateApi", "SoonBlockedPrivateApi")
class SystemCalls {
    private val context: Context = Class.forName("android.app.ActivityThread").let { type ->
        val thread = type.getMethod("systemMain").invoke(null)
        type.getMethod("getSystemContext").invoke(thread) as Context
    }
    private val inputGlobal = Class.forName("android.hardware.input.InputManagerGlobal").getMethod("getInstance").invoke(null)!!
    private val injectMethod = inputGlobal.javaClass.getMethod("injectInputEvent", InputEvent::class.java, Int::class.java)
    private val setDisplayId = InputEvent::class.java.getMethod("setDisplayId", Int::class.java)
    private var downTime = 0L

    /** False when Android refused the event. */
    fun inject(touch: Request.Touch, isCancel: Boolean = false): Boolean {
        val now = SystemClock.uptimeMillis()
        val count = touch.points.size
        // Without a time of its own yet, this lifts a finger that an earlier helper put down: Android refuses a time before that press.
        if (downTime == 0L || touch.action == TouchAction.DOWN && count == 1) downTime = now
        val properties = Array(count) { i ->
            MotionEvent.PointerProperties().apply { id = touch.points[i].id; toolType = MotionEvent.TOOL_TYPE_FINGER }
        }
        val coords = Array(count) { i ->
            MotionEvent.PointerCoords().apply { x = touch.points[i].x; y = touch.points[i].y; pressure = 1f; size = 1f }
        }
        val index = touch.points.indexOfFirst { it.id == touch.pointerId }
        val action = if (isCancel) MotionEvent.ACTION_CANCEL else encodeAction(touch.action, index, count)
        // Device 0 is no real device: the dispatcher keeps its touches apart from the touchscreen's.
        val event = MotionEvent.obtain(
            downTime, now, action, count, properties, coords, 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0,
        )
        return injectOn(event, touch.displayId)
    }

    /** The first finger down and the last finger up are plain DOWN and UP, the others carry their index. */
    private fun encodeAction(action: TouchAction, index: Int, count: Int): Int {
        val shifted = index shl MotionEvent.ACTION_POINTER_INDEX_SHIFT
        return when (action) {
            TouchAction.MOVE -> MotionEvent.ACTION_MOVE
            TouchAction.DOWN -> if (count == 1) MotionEvent.ACTION_DOWN else MotionEvent.ACTION_POINTER_DOWN or shifted
            TouchAction.UP -> if (count == 1) MotionEvent.ACTION_UP else MotionEvent.ACTION_POINTER_UP or shifted
        }
    }

    /** A mouse event the app took, handed on as it was. Anything else is dropped. */
    fun forwardMouse(bytes: ByteArray) {
        val parcel = Parcel.obtain()
        val event = try {
            parcel.unmarshall(bytes, 0, bytes.size)
            parcel.setDataPosition(0)
            MotionEvent.CREATOR.createFromParcel(parcel)
        } finally {
            parcel.recycle()
        }
        if (event.isFromSource(InputDevice.SOURCE_MOUSE)) injectRaw(event)
        event.recycle()
    }

    private fun injectOn(event: MotionEvent, displayId: Int): Boolean {
        setDisplayId.invoke(event, displayId)
        return injectRaw(event).also { event.recycle() }
    }

    private fun injectRaw(event: InputEvent) = injectMethod.invoke(inputGlobal, event, INJECT_ASYNC) as Boolean

    fun setMouseScaling(isEnabled: Boolean, displayId: Int) {
        val manager = context.getSystemService(InputManager::class.java)
        InputManager::class.java.getMethod("setMouseScalingEnabled", Boolean::class.java, Int::class.java)
            .invoke(manager, isEnabled, displayId)
    }

    fun findFocused(ignored: Set<String>): FocusedTask? {
        val type = Class.forName("android.app.ActivityTaskManager")
        val manager = type.getMethod("getInstance").invoke(null)
        @Suppress("UNCHECKED_CAST")
        val tasks = type.getMethod("getTasks", Int::class.java).invoke(manager, MAX_TASKS) as List<ActivityManager.RunningTaskInfo>
        return tasks.firstNotNullOfOrNull { describe(it, ignored) }
    }

    private fun describe(task: ActivityManager.RunningTaskInfo, ignored: Set<String>): FocusedTask? {
        val packageName = task.topActivity?.packageName ?: return null
        val displayId = field(task, "displayId") as Int
        val isCandidate = field(task, "isFocused") == true && field(task, "isVisible") == true && displayId == 0 &&
            field(task, "topActivityType") == ACTIVITY_TYPE_STANDARD && packageName !in ignored
        if (!isCandidate) return null
        val frame = (field(task, "topActivityMainWindowFrame") as Rect?)?.takeUnless { it.isEmpty } ?: windowBounds(task)
        return FocusedTask(packageName, task.taskId, displayId, frame.left, frame.top, frame.right, frame.bottom)
    }

    private fun windowBounds(task: ActivityManager.RunningTaskInfo): Rect {
        val configuration = field(task, "configuration")!!
        val window = field(configuration, "windowConfiguration")!!
        return window.javaClass.getMethod("getBounds").invoke(window) as Rect
    }

    private fun field(target: Any, name: String): Any? = target.javaClass.getField(name).get(target)

    fun packageInfo(packageName: String, user: Int): PackageInfo? = runCatching {
        PackageManager::class.java.getMethod("getPackageInfoAsUser", String::class.java, Int::class.java, Int::class.java)
            .invoke(context.packageManager, packageName, PackageManager.GET_SIGNING_CERTIFICATES, user) as PackageInfo
    }.onFailure { Log.w(HelperMain.TAG, "no $packageName for user $user", it) }.getOrNull()

    fun archiveInfo(path: String): PackageInfo? =
        context.packageManager.getPackageArchiveInfo(path, PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong()))

    /** Puts our own service in or takes it out of the user's list of accessibility services; the others stay as they are. */
    fun setServiceOn(service: String, user: Int, isOn: Boolean) {
        val current = settings("get", user, ENABLED_SERVICES).trim().takeUnless { it == "null" }.orEmpty()
        val others = current.split(":").filter { it.isNotBlank() && it != service }
        val next = if (isOn) others + service else others
        if (next.isEmpty()) settings("delete", user, ENABLED_SERVICES) else settings("put", user, ENABLED_SERVICES, next.joinToString(":"))
        if (isOn) settings("put", user, "accessibility_enabled", "1")
    }

    // Only its output is read: a warning on the error stream must not end up in the list of services.
    // Android's own settings tool with fixed arguments, no shell: the settings provider refuses this process's borrowed system context.
    private fun settings(verb: String, user: Int, key: String, value: String? = null): String {
        val command = listOfNotNull("/system/bin/settings", verb, "--user", user.toString(), "secure", key, value)
        val process = ProcessBuilder(command).redirectError(File("/dev/null")).start()
        val text = process.inputStream.bufferedReader().readText()
        if (!process.waitFor(5, TimeUnit.SECONDS) || process.exitValue() != 0) error("settings $verb $key failed: $text")
        return text
    }

    private companion object {
        const val INJECT_ASYNC = 0
        const val MAX_TASKS = 12
        const val ACTIVITY_TYPE_STANDARD = 1
        const val ENABLED_SERVICES = "enabled_accessibility_services"
    }
}
