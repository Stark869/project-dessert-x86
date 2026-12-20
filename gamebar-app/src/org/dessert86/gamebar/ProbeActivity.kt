package org.dessert86.gamebar

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.util.Log
import android.view.Gravity
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.PointerIcon
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.dessert86.gamebar.helper.HelperClient
import org.dessert86.gamebar.helper.HelperState
import org.lineageos.pckeymapper.KeyMapperService
import org.lineageos.pckeymapper.core.TouchAction
import org.lineageos.pckeymapper.core.TouchPoint

/** Temporary (plan, Task 3): proves on the laptop that the helper can do what the game keys need. Started with KernelSU's su. */
class ProbeActivity : Activity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val client by lazy { HelperClient.get(this) }
    private val prefs by lazy { getSharedPreferences("probe", Context.MODE_PRIVATE) }
    private lateinit var report: TextView
    private lateinit var prompt: TextView
    private lateinit var area: TextView
    private lateinit var startButton: Button
    private val touches = mutableListOf<MotionEvent>()
    private var pointerEventsHere = 0
    private var keysHere = 0

    override fun onCreate(saved: Bundle?) {
        super.onCreate(saved)
        setContentView(buildView())
        if (prefs.getBoolean("afterKill", false)) {
            prefs.edit().remove("afterKill").apply()
            report.text = prefs.getString("report", "")
            launchTest(::runAfterKill)
        }
    }

    override fun onDestroy() {
        KeyMapperService.probe = null
        KeyMapperService.instance?.setMotionSources(0)
        scope.cancel()
        super.onDestroy()
    }

    private fun buildView(): View {
        val pad = (16 * resources.displayMetrics.density).toInt()
        val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(pad, pad, pad, pad) }
        fun text(size: Float) = TextView(this).apply { textSize = size; setPadding(0, pad / 2, 0, pad / 2) }.also(column::addView)
        text(24f).text = "Game Bar test"
        prompt = text(18f).apply { text = "Press Start, then follow what this line says. Allow root if KernelSU asks." }
        startButton = Button(this).apply { text = "Start"; setOnClickListener { launchTest(::runAll) } }.also(column::addView)
        area = TextView(this).apply {
            text = "test area"; gravity = Gravity.CENTER; setBackgroundColor(Color.rgb(213, 231, 215)); setTextColor(Color.BLACK)
            setOnTouchListener { _, event -> touches += MotionEvent.obtain(event); true }
            setOnHoverListener { _, _ -> pointerEventsHere++; false }
        }
        column.addView(area, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, pad * 12))
        Button(this).apply { text = "Copy report"; setOnClickListener { copyReport() } }.also(column::addView)
        report = text(14f).apply { setTextIsSelectable(true) }
        return ScrollView(this).apply {
            addView(column)
            setOnApplyWindowInsetsListener { v, insets ->
                val bars = insets.getInsets(WindowInsets.Type.systemBars())
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                insets
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        keysHere++
        return super.dispatchKeyEvent(event)
    }

    private fun copyReport() =
        getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Game Bar test", report.text))

    private fun launchTest(test: suspend () -> Unit) {
        startButton.isEnabled = false
        scope.launch {
            runCatching { test() }.onFailure { if (it !is kotlinx.coroutines.CancellationException) say("FAIL test stopped: $it") }
            startButton.isEnabled = true
        }
    }

    private fun say(line: String) {
        Log.i(TAG, line)
        report.append("$line\n")
        prefs.edit().putString("report", report.text.toString()).commit()
    }

    private fun check(name: String, isOk: Boolean, detail: String = "") = say("${if (isOk) "ok  " else "FAIL"} $name $detail")

    private suspend fun waitFor(ms: Long, condition: () -> Boolean): Boolean {
        val end = android.os.SystemClock.uptimeMillis() + ms
        while (!condition()) {
            if (android.os.SystemClock.uptimeMillis() > end) return false
            delay(50)
        }
        return true
    }

    private suspend fun su(vararg arguments: String): String = withContext(Dispatchers.IO) {
        runCatching {
            val process = ProcessBuilder(listOf("su") + arguments).redirectErrorStream(true).start()
            process.outputStream.close()
            val output = StringBuilder()
            val reader = Thread { runCatching { process.inputStream.bufferedReader().forEachLine { output.append(it).append('\n') } } }.apply { start() }
            if (!process.waitFor(30, TimeUnit.SECONDS)) process.destroy()
            reader.join(1000)
            output.toString().trim()
        }.getOrElse { "su failed: ${it.message}" }
    }

    private suspend fun runAll() {
        report.text = ""
        say("Game Bar test on ${Build.MODEL}, ${Build.DISPLAY}, SDK ${Build.VERSION.SDK_INT}")
        prompt.text = "Starting the helper. Allow root if KernelSU asks."
        say("shell id: ${su("2000", "-c", "id")}")
        su("2000", "-c", "pkill -f 'gamebar.helper.HelperMai[n]'")
        say("start: " + su(
            "2000", "-c",
            "setsid app_process -Djava.class.path=$packageCodePath -Dgamebar.probe=1 /system/bin org.dessert86.gamebar.helper.HelperMain " +
                "</dev/null >/data/local/tmp/gamebar-helper.log 2>&1 &",
        ).ifEmpty { "started" })
        val isConnected = waitFor(15_000) { client.state.value == HelperState.CONNECTED }
        check("helper connected", isConnected, client.state.value.name)
        if (!isConnected) return finishTest()

        client.setServiceOn(true)
        val isServiceOn = waitFor(10_000) { KeyMapperService.instance != null }
        check("accessibility service switched on", isServiceOn)
        testFocus()
        testTouch()
        if (isServiceOn) {
            testKeys()
            testMouse()
            testHiddenPointer("null icon", PointerIcon.getSystemIcon(this, PointerIcon.TYPE_NULL))
            val clear = Bitmap.createBitmap(32, 32, Bitmap.Config.ARGB_8888)
            testHiddenPointer("transparent icon", PointerIcon.create(clear, 0f, 0f))
        }
        prompt.text = "The app now closes itself with a finger held down. Open \"Game Bar test\" again."
        delay(4000)
        val (x, y) = areaPoint(0.5f)
        client.touch(TouchAction.DOWN, 0, listOf(TouchPoint(0, x, y)), 0)
        say("finger held, app killed on purpose")
        prefs.edit().putBoolean("afterKill", true).commit()
        delay(500)
        Process.killProcess(Process.myPid())
    }

    private suspend fun runAfterKill() {
        prompt.text = "Finishing ..."
        check("helper still there after the app died", waitFor(8_000) { client.state.value == HelperState.CONNECTED })
        delay(1000)
        testTouch()
        finishTest()
    }

    private fun finishTest() {
        scope.launch {
            say("--- helper log")
            say(su("-c", "logcat -d -s GameBarHelper:V | tail -n 40; tail -n 15 /data/local/tmp/gamebar-helper.log"))
            say("--- done")
            prompt.text = "Done. Press \"Copy report\" and send it to Claude."
        }
    }

    private suspend fun testFocus() {
        var isAnswered = false
        client.refreshFocus { isAnswered = true }
        waitFor(3_000) { isAnswered }
        val window = client.focused
        check("focused window", window?.packageName == packageName, window.toString())
    }

    private fun areaPoint(fx: Float): Pair<Float, Float> {
        val place = IntArray(2).also(area::getLocationOnScreen)
        return (place[0] + area.width * fx) to (place[1] + area.height * 0.5f)
    }

    private suspend fun testTouch() {
        touches.clear()
        val (x, y) = areaPoint(0.3f)
        val (x2, _) = areaPoint(0.7f)
        val a = TouchPoint(0, x, y)
        val b = TouchPoint(1, x2, y)
        client.touch(TouchAction.DOWN, 0, listOf(a), 0)
        val isDown = waitFor(2_000) { touches.any { it.actionMasked == MotionEvent.ACTION_DOWN } }
        val down = touches.firstOrNull()
        val isPlaced = down != null && abs(down.rawX - x) < 2 && abs(down.rawY - y) < 2 && down.isFromSource(InputDevice.SOURCE_TOUCHSCREEN)
        check("one finger", isDown && isPlaced, "wanted $x,$y got ${down?.rawX},${down?.rawY} source ${down?.source}")
        client.touch(TouchAction.DOWN, 1, listOf(a, b), 0)
        check("two fingers", waitFor(2_000) { touches.any { it.pointerCount == 2 } })
        client.touch(TouchAction.UP, 1, listOf(a, b), 0)
        client.touch(TouchAction.UP, 0, listOf(a), 0)
        check("fingers up", waitFor(2_000) { touches.lastOrNull()?.actionMasked == MotionEvent.ACTION_UP })
    }

    private suspend fun testKeys() {
        var seen = 0
        keysHere = 0
        KeyMapperService.probe = { event -> (event is KeyEvent && event.keyCode == KeyEvent.KEYCODE_W).also { if (it) seen++ } }
        prompt.text = "Press the W key."
        val isSeen = waitFor(20_000) { seen >= 2 }
        delay(300)
        check("W key taken from the app in front", isSeen && keysHere == 0, "service $seen, app $keysHere")
        KeyMapperService.probe = null
    }

    private suspend fun testMouse() {
        val service = KeyMapperService.instance ?: return
        var moves = 0
        var withMovement = 0
        KeyMapperService.probe = { event ->
            if (event is MotionEvent) {
                moves++
                if (event.getAxisValue(MotionEvent.AXIS_RELATIVE_X) != 0f) withMovement++
            }
            false
        }
        service.setMotionSources(InputDevice.SOURCE_MOUSE or InputDevice.SOURCE_MOUSE_RELATIVE)
        client.setMouseScaling(false, 0)
        delay(300)
        pointerEventsHere = 0
        prompt.text = "Move the mouse (or touchpad) over the green area for a few seconds."
        waitFor(20_000) { moves > 60 }
        check("mouse captured", moves > 10 && pointerEventsHere == 0, "service $moves, with movement $withMovement, app $pointerEventsHere")
        client.setMouseScaling(true, 0)
        service.setMotionSources(0)
        KeyMapperService.probe = null
    }

    /** The icon is set by a window under the pointer; the mouse is taken right after, so nothing sets it back. */
    private suspend fun testHiddenPointer(name: String, icon: PointerIcon) {
        val service = KeyMapperService.instance ?: return
        val windows = service.getSystemService(WindowManager::class.java)
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY, WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE, PixelFormat.TRANSLUCENT,
        )
        var hovers = 0
        val cover = View(service).apply { pointerIcon = icon; setOnHoverListener { _, _ -> hovers++; false } }
        var answer: Boolean? = null
        KeyMapperService.probe = { event ->
            val key = (event as? KeyEvent)?.takeIf { it.action == KeyEvent.ACTION_DOWN }?.keyCode
            if (key == KeyEvent.KEYCODE_Y) answer = true
            if (key == KeyEvent.KEYCODE_N) answer = false
            key == KeyEvent.KEYCODE_Y || key == KeyEvent.KEYCODE_N
        }
        windows.addView(cover, params)
        try {
            prompt.text = "Move the mouse for a few seconds ..."
            waitFor(15_000) { hovers > 20 }
            service.setMotionSources(InputDevice.SOURCE_MOUSE)
            params.flags = params.flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
            windows.updateViewLayout(cover, params)
            prompt.text = "Keep moving the mouse. Can you see the pointer? Press Y or N."
            waitFor(30_000) { answer != null }
            say("info pointer with $name: ${when (answer) { true -> "visible"; false -> "hidden"; null -> "no answer" }} ($hovers hovers)")
        } finally {
            service.setMotionSources(0)
            KeyMapperService.probe = null
            runCatching { windows.removeView(cover) }
        }
    }

    private companion object {
        const val TAG = "GameBarProbe"
    }
}
