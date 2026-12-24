package org.dessert86.gamebar.core

/** What the bar shows over the app in front. */
enum class BarContent { NONE, NORMAL, GAME_ALL, GAME_KEYS }

/** The app in front; [isListedAsGame] is Android's own category for it, [hasProfile] says that keys were set up for it. */
data class FrontApp(val packageName: String, val isListedAsGame: Boolean, val hasProfile: Boolean = false)

private fun isGame(app: FrontApp, s: BarSettings): Boolean = when (s.kinds[app.packageName] ?: AppKind.AUTO) {
    AppKind.AUTO -> app.isListedAsGame || app.hasProfile
    AppKind.GAME -> true
    AppKind.NORMAL -> false
}

private fun isIncluded(app: FrontApp, s: BarSettings): Boolean = s.isOn && (!s.onlyChosen || app.packageName in s.chosen)

/** [app] is null on the desktop and over this app itself; [isUsable] is false when the laptop is locked or its screen is off. */
fun contentFor(app: FrontApp?, s: BarSettings, isUsable: Boolean): BarContent = when {
    app == null || !isUsable || !isIncluded(app, s) -> BarContent.NONE
    !isGame(app, s) -> BarContent.NORMAL
    s.gameMode == GameMode.KEYS_ONLY -> BarContent.GAME_KEYS
    else -> BarContent.GAME_ALL
}

/** Keys become touches only in games the bar is meant for. */
fun isMappingAllowed(app: FrontApp?, s: BarSettings): Boolean = app != null && isIncluded(app, s) && isGame(app, s)

/** Settings after keys were set up for [packageName]: whatever would keep them from working there is lifted. */
fun BarSettings.withGame(packageName: String): BarSettings = copy(
    chosen = if (onlyChosen) chosen + packageName else chosen,
    kinds = if (kinds[packageName] == AppKind.NORMAL) kinds + (packageName to AppKind.GAME) else kinds,
)

/** Which of the [available] readings (positions, in their order) the bar shows. None while folded: only the handle is left. */
fun readingsFor(content: BarContent, isFolded: Boolean, s: BarSettings, available: List<String>): List<Int> =
    if (isFolded || content == BarContent.NONE || content == BarContent.GAME_KEYS) emptyList()
    else available.indices.filter { available[it] in s.readings }
