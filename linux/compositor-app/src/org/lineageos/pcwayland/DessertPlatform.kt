package org.lineageos.pcwayland

import android.hardware.display.DisplayManager
import android.graphics.RectF
import android.util.SparseArray
import java.io.FileDescriptor
import java.io.FileInputStream

/**
 * Project Dessert x86: what upstream reaches as a platform-signed app (hidden APIs, or API 36.1 the SDK here does not offer),
 * done the way an ordinary app can on Google's image. Constants are compile-time values (no API call at run time);
 * the display topology is public on the device (API 36.1) and read by reflection; FIONREAD goes through
 * FileInputStream.available, which issues the same ioctl. Everything else that needs the platform key (moving a
 * task to a display, screenshots, silent and renamed notifications) is left out where it is used.
 */
internal object DessertPlatform {
    /** MotionEvent.CLASSIFICATION_MULTI_FINGER_SWIPE */
    const val CLASSIFICATION_MULTI_FINGER_SWIPE = 4

    /** MotionEvent.AXIS_GESTURE_SWIPE_FINGER_COUNT */
    const val AXIS_GESTURE_SWIPE_FINGER_COUNT = 53

    /** Notification.EXTRA_SUBSTITUTE_APP_NAME: ignored without SUBSTITUTE_NOTIFICATION_APP_NAME, harmless. */
    const val EXTRA_SUBSTITUTE_APP_NAME = "android.substName"

    /** DisplayManager.getDisplayTopology().getAbsoluteBounds(), or null (no topology, or an older Android). */
    fun displayPlaces(manager: DisplayManager): SparseArray<RectF>? = runCatching {
        val topology = DisplayManager::class.java.getMethod("getDisplayTopology").invoke(manager) ?: return null
        @Suppress("UNCHECKED_CAST")
        topology.javaClass.getMethod("getAbsoluteBounds").invoke(topology) as SparseArray<RectF>?
    }.getOrNull()

    /** Bytes waiting in a pipe (FIONREAD). The stream does not own [fd]: it is never closed here. */
    fun queuedBytes(fd: FileDescriptor): Int = runCatching { FileInputStream(fd).available() }.getOrDefault(0)
}
