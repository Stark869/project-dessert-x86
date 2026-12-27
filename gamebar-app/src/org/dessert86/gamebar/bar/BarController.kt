package org.dessert86.gamebar.bar

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.view.accessibility.AccessibilityWindowInfo
import android.widget.Toast
import de.dessertbar.monitor.MonitorBridge
import org.dessert86.gamebar.BarSettingsStore
import org.dessert86.gamebar.core.BarContent
import org.dessert86.gamebar.core.BarPlace
import org.dessert86.gamebar.core.FrontApp
import org.dessert86.gamebar.core.TitleBar
import org.dessert86.gamebar.core.barCorner
import org.dessert86.gamebar.core.contentFor
import org.dessert86.gamebar.core.placeOf
import org.dessert86.gamebar.core.readingsFor
import org.dessert86.gamebar.helper.HelperClient
import org.dessert86.gamebar.helper.HelperState
import org.lineageos.pckeymapper.GameWindow
import org.lineageos.pckeymapper.R

/** Decides what the bar shows over the app in front and keeps its window, readings and place in step. Main thread only. */
class BarController(
    private val service: AccessibilityService,
    private val store: BarSettingsStore,
    private val port: HelperClient,
    private val keys: KeysActions,
    /** The screen went on or off, or the laptop was unlocked. */
    private val onScreenChanged: () -> Unit,
    /** The bar is now here on the screen, or gone. */
    private val onPlaced: (Rect?) -> Unit,
) : BarOverlay.Actions {
    interface KeysActions {
        fun toggleKeys()
        fun openEditor()
    }

    data class Mapping(val hasProfile: Boolean, val isRunning: Boolean, val isPaused: Boolean, val isAiming: Boolean, val isEditorOpen: Boolean)

    private val main = Handler(Looper.getMainLooper())
    private val overlay = BarOverlay(service, this)
    private val readings = Readings(service) { values = it; render() }
    private val screenshot = ScreenshotAction(service, overlay::setHiddenForScreenshot)
    private val power = service.getSystemService(PowerManager::class.java)
    private val keyguard = service.getSystemService(KeyguardManager::class.java)
    private val gameCategory = HashMap<String, Boolean>()
    private val titleBar = service.resources.displayMetrics.density.let { TitleBar((TITLE_DP * it).toInt(), (BUTTONS_DP * it).toInt()) }
    private var window: GameWindow? = null
    private var front: FrontApp? = null
    private var mapping = Mapping(false, false, false, false, false)
    private var values: Array<String>? = null
    private val delayedRender = Runnable { render() }
    private val screenEvents = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            render()
            onScreenChanged()
        }
    }

    init {
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        service.registerReceiver(screenEvents, filter, Context.RECEIVER_NOT_EXPORTED)
    }

    fun frontOf(window: GameWindow?, hasProfile: Boolean): FrontApp? = window?.let { FrontApp(it.packageName, isListedAsGame(it.packageName), hasProfile) }

    private fun isListedAsGame(packageName: String): Boolean = gameCategory.getOrPut(packageName) {
        runCatching { service.packageManager.getApplicationInfo(packageName, 0).category == ApplicationInfo.CATEGORY_GAME }.getOrDefault(false)
    }

    /** Without the helper: the focused app window as the accessibility service sees it, so the bar works on any system. */
    fun fallbackWindow(): GameWindow? {
        if (port.state.value == HelperState.CONNECTED && !port.isFocusUnknown) return null
        val focused = runCatching { service.windows }.getOrNull().orEmpty()
            .firstOrNull { it.type == AccessibilityWindowInfo.TYPE_APPLICATION && it.isFocused } ?: return null
        val packageName = focused.root?.packageName?.toString() ?: return null
        if (packageName == service.packageName || packageName in homePackages) return null
        val bounds = Rect().also(focused::getBoundsInScreen)
        return GameWindow(packageName, -1, focused.displayId, bounds)
    }

    private val homePackages: Set<String> by lazy {
        service.packageManager.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)
            .map { it.activityInfo.packageName }.toSet()
    }

    /** A new app in front waits a moment, so focus moving between windows does not make the bar flicker. */
    fun update(window: GameWindow?, front: FrontApp?, mapping: Mapping) {
        if (isStopped) return
        val isNewApp = front?.packageName != this.front?.packageName
        this.window = window
        this.front = front
        this.mapping = mapping
        main.removeCallbacks(delayedRender)
        if (isNewApp) {
            // Same window, moved and refilled after the wait; hidden meanwhile so it never shows over the wrong app.
            overlay.setHidden(true)
            values = null
            main.postDelayed(delayedRender, SETTLE_MS)
        } else {
            render()
        }
    }

    /** False when the laptop is locked or its screen is off. */
    fun isUsable() = power.isInteractive && !keyguard.isKeyguardLocked

    private fun render() {
        if (isStopped) return
        val s = store.settings.value
        val win = window
        val app = front
        val content = if (mapping.isEditorOpen || win == null) BarContent.NONE else contentFor(app, s, isUsable())
        if (content == BarContent.NONE || app == null || win == null) {
            readings.stop()
            if (!screenshot.isRunning) overlay.hide()
            onPlaced(null)
            return
        }
        val place = s.places[app.packageName] ?: DEFAULT_PLACE
        val shown = readingsFor(content, place.isFolded, s, MonitorBridge.KEYS.asList())
        if (shown.isEmpty()) readings.stop() else readings.start(s.intervalSeconds, s.useRoot)
        val model = BarModel(content, shown.map(::readingOf), keysState(), place.isFolded)
        overlay.show(model, isTouchable = !mapping.isAiming) { w, h ->
            val (x, y) = barCorner(place, w, h, win.bounds.width(), win.bounds.height(), titleBar)
            (win.bounds.left + x) to (win.bounds.top + y)
        }
        onPlaced(overlay.bounds)
    }

    private fun readingOf(index: Int): Reading {
        val value = values?.getOrNull(index) ?: "—"
        val celsius = if (MonitorBridge.KEYS[index] == "temp") value.filter(Char::isDigit).toIntOrNull() else null
        val color = when {
            celsius == null -> BarOverlay.ON_SURFACE
            celsius >= HOT_C -> BarOverlay.HOT
            celsius >= WARM_C -> BarOverlay.WARM
            else -> BarOverlay.ON_SURFACE
        }
        return Reading(MonitorBridge.shortLabel(service, index), value, color)
    }

    private fun keysState() = when {
        port.state.value != HelperState.CONNECTED -> KeysState.NO_HELPER
        !mapping.hasProfile -> KeysState.HIDDEN
        mapping.isRunning && !mapping.isPaused -> KeysState.ON
        else -> KeysState.OFF
    }

    override fun onScreenshot() = screenshot.take()

    override fun onKeys() = ifHelper { keys.toggleKeys() }

    override fun onEdit() = ifHelper { keys.openEditor() }

    private fun ifHelper(action: () -> Unit) {
        if (port.state.value == HelperState.CONNECTED) action() else Toast.makeText(service, R.string.bar_needs_helper, Toast.LENGTH_LONG).show()
    }

    override fun onFoldToggle() {
        val app = front ?: return
        store.update { s ->
            val place = s.places[app.packageName] ?: DEFAULT_PLACE
            s.copy(places = s.places + (app.packageName to place.copy(isFolded = !place.isFolded)))
        }
        render()
    }

    override fun onDragged(x: Int, y: Int) {
        val app = front ?: return
        val win = window?.bounds ?: return
        val (fx, fy) = placeOf(x - win.left, y - win.top, overlay.width, overlay.height, win.width(), win.height())
        store.update { s ->
            val folded = s.places[app.packageName]?.isFolded ?: false
            s.copy(places = s.places + (app.packageName to BarPlace(fx, fy, folded)))
        }
        render()
    }

    private var isStopped = false

    /** For good: the service is going away, and its windows with it. */
    fun stop() {
        isStopped = true
        main.removeCallbacks(delayedRender)
        runCatching { service.unregisterReceiver(screenEvents) }
        readings.shutdown()
        overlay.hide()
    }

    private companion object {
        val DEFAULT_PLACE = BarPlace(0.5f, 0f, isFolded = false)
        const val SETTLE_MS = 150L

        // A desktop window's title bar as Googlebook draws it, measured on the screen.
        const val TITLE_DP = 40
        const val BUTTONS_DP = 170
        const val WARM_C = 70
        const val HOT_C = 85
    }
}
