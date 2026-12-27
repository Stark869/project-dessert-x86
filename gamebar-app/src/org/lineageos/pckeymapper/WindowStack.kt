package org.lineageos.pckeymapper

import android.accessibilityservice.AccessibilityService
import android.graphics.Region
import android.view.accessibility.AccessibilityWindowInfo
import kotlin.math.floor

/**
 * The windows that take a click, as the accessibility service reports them (`flagRetrieveInteractiveWindows`):
 * the taskbar, the Start menu, the notification and quick settings panels, other apps, the hint of this app.
 * Windows that take no touch (the key labels) are not in the list. Read once per change of the windows, so a
 * mouse move costs no call to the system.
 */
class WindowStack(private val service: AccessibilityService) {
    private class Area(val packageName: String?, val layer: Int, val region: Region)

    private class Snapshot(val displayId: Int, val areas: List<Area>)

    private var snapshot: Snapshot? = null

    /** The windows changed: the next question reads them again. */
    fun invalidate() {
        snapshot = null
    }

    /**
     * Whether [game] is the window seen at ([x], [y]) on the screen: inside its bounds and under no other window.
     * When no window is listed there (the service not connected yet), the bounds decide alone.
     */
    fun isGameAt(game: GameWindow, x: Float, y: Float): Boolean {
        val px = floor(x).toInt()
        val py = floor(y).toInt()
        if (!game.bounds.contains(px, py)) return false
        val top = findAreas(game.displayId).firstOrNull { it.region.contains(px, py) } ?: return true
        return top.packageName == game.packageName
    }

    private fun findAreas(displayId: Int): List<Area> {
        val current = snapshot?.takeIf { it.displayId == displayId }
        if (current != null) return current.areas
        return readAreas(displayId).also { snapshot = Snapshot(displayId, it) }
    }

    /** Top first: a greater layer is drawn over a lesser one. */
    private fun readAreas(displayId: Int): List<Area> {
        val windows = runCatching { service.windowsOnAllDisplays.get(displayId) }.getOrNull().orEmpty()
        return windows.map(::buildArea).sortedByDescending { it.layer }
    }

    private fun buildArea(window: AccessibilityWindowInfo): Area {
        val region = Region()
        window.getRegionInScreen(region)
        return Area(window.root?.packageName?.toString(), window.layer, region)
    }
}
