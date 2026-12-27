package org.dessert86.gamebar.core

import org.lineageos.pckeymapper.core.MiniJson

/** How an app is treated: AUTO follows Android's own game category. */
enum class AppKind { AUTO, GAME, NORMAL }

/** What a game gets: readings, screenshot and keys, or only the keys. */
enum class GameMode { EVERYTHING, KEYS_ONLY }

/** Where the bar is in an app's window, as fractions of it, and whether it is folded to its handle. */
data class BarPlace(val x: Float, val y: Float, val isFolded: Boolean)

data class BarSettings(
    val isOn: Boolean = false,
    /** True: the bar appears only over the apps in [chosen]. */
    val onlyChosen: Boolean = false,
    val chosen: Set<String> = emptySet(),
    val kinds: Map<String, AppKind> = emptyMap(),
    val gameMode: GameMode = GameMode.EVERYTHING,
    /** Keys of the readings shown (Dessert Bar's names). */
    val readings: Set<String> = setOf("temp", "cpu", "ram"),
    val intervalSeconds: Int = 3,
    val useRoot: Boolean = false,
    val systemColors: Boolean = false,
    val places: Map<String, BarPlace> = emptyMap(),
) {
    companion object {
        val INTERVALS = 1..15
    }
}

/** The settings file. A field that is missing or makes no sense gets its default, so a damaged file never stops the app. */
object BarSettingsCodec {
    fun encode(s: BarSettings): String = MiniJson.write(
        mapOf(
            "on" to s.isOn,
            "onlyChosen" to s.onlyChosen,
            "chosen" to s.chosen.toList(),
            "kinds" to s.kinds.mapValues { it.value.name },
            "gameMode" to s.gameMode.name,
            "readings" to s.readings.toList(),
            "interval" to s.intervalSeconds,
            "root" to s.useRoot,
            "systemColors" to s.systemColors,
            "places" to s.places.mapValues { (_, p) -> mapOf("x" to p.x, "y" to p.y, "folded" to p.isFolded) },
        ),
    )

    fun decode(text: String): BarSettings {
        val defaults = BarSettings()
        val root = runCatching { MiniJson.parse(text) }.getOrNull() as? Map<*, *> ?: return defaults
        return BarSettings(
            isOn = root["on"] as? Boolean ?: defaults.isOn,
            onlyChosen = root["onlyChosen"] as? Boolean ?: defaults.onlyChosen,
            chosen = strings(root["chosen"]) ?: defaults.chosen,
            kinds = entries(root["kinds"]) { value -> AppKind.entries.find { it.name == value } },
            gameMode = GameMode.entries.find { it.name == root["gameMode"] } ?: defaults.gameMode,
            readings = strings(root["readings"]) ?: defaults.readings,
            intervalSeconds = ((root["interval"] as? Number)?.toInt() ?: defaults.intervalSeconds).coerceIn(BarSettings.INTERVALS),
            useRoot = root["root"] as? Boolean ?: defaults.useRoot,
            systemColors = root["systemColors"] as? Boolean ?: defaults.systemColors,
            places = entries(root["places"], ::place),
        )
    }

    private fun strings(raw: Any?): Set<String>? = (raw as? List<*>)?.filterIsInstance<String>()?.toSet()

    private fun <T : Any> entries(raw: Any?, decode: (Any?) -> T?): Map<String, T> =
        (raw as? Map<*, *>).orEmpty().entries.mapNotNull { (key, value) -> decode(value)?.let { key.toString() to it } }.toMap()

    private fun place(raw: Any?): BarPlace? {
        val fields = raw as? Map<*, *> ?: return null
        val x = (fields["x"] as? Number)?.toFloat() ?: return null
        val y = (fields["y"] as? Number)?.toFloat() ?: return null
        return BarPlace(x, y, fields["folded"] as? Boolean ?: false)
    }
}
