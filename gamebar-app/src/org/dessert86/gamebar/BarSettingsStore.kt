package org.dessert86.gamebar

import android.content.Context
import java.io.File
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.dessert86.gamebar.core.BarSettings
import org.dessert86.gamebar.core.BarSettingsCodec

/** The bar's settings, one file, shared by the service and the app window. */
class BarSettingsStore private constructor(context: Context) {
    private val file = File(context.filesDir, "bar-settings.json")
    private val state = MutableStateFlow(if (file.exists()) BarSettingsCodec.decode(file.readText()) else BarSettings())

    val settings: StateFlow<BarSettings> get() = state

    @Synchronized
    fun update(change: (BarSettings) -> BarSettings) {
        val next = change(state.value)
        if (next == state.value) return
        val temp = File(file.parentFile, "${file.name}.tmp")
        temp.writeText(BarSettingsCodec.encode(next))
        temp.renameTo(file)
        state.value = next
    }

    companion object {
        @Volatile
        private var instance: BarSettingsStore? = null

        fun get(context: Context): BarSettingsStore =
            instance ?: synchronized(this) { instance ?: BarSettingsStore(context.applicationContext).also { instance = it } }
    }
}
