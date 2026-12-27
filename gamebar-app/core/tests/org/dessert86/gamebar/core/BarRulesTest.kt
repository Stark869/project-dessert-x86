package org.dessert86.gamebar.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BarRulesTest {
    private val normal = FrontApp("com.example.notes", isListedAsGame = false)
    private val game = FrontApp("com.example.game", isListedAsGame = true)
    private val on = BarSettings(isOn = true)
    private val chosenOnly = on.copy(onlyChosen = true, chosen = setOf("com.example.notes", "com.example.game", "com.gone.app"))

    private fun content(app: FrontApp?, s: BarSettings) = contentFor(app, s, isUsable = true)

    @Test fun normalAppGetsReadings() = assertEquals(BarContent.NORMAL, content(normal, on))
    @Test fun gameGetsEverything() = assertEquals(BarContent.GAME_ALL, content(game, on))
    @Test fun gameGetsKeysOnly() = assertEquals(BarContent.GAME_KEYS, content(game, on.copy(gameMode = GameMode.KEYS_ONLY)))
    @Test fun keysOnlyDoesNotTouchNormalApps() = assertEquals(BarContent.NORMAL, content(normal, on.copy(gameMode = GameMode.KEYS_ONLY)))

    @Test fun chosenNormalApp() = assertEquals(BarContent.NORMAL, content(normal, chosenOnly))
    @Test fun chosenGame() = assertEquals(BarContent.GAME_ALL, content(game, chosenOnly))
    @Test fun filteredNormalApp() = assertEquals(BarContent.NONE, content(normal, on.copy(onlyChosen = true)))

    @Test fun filteredGameGetsNoBarAndNoKeys() {
        val s = on.copy(onlyChosen = true)
        assertEquals(BarContent.NONE, content(game, s))
        assertFalse(isMappingAllowed(game, s))
    }

    @Test fun choiceIsIgnoredWhenTheFilterIsOff() =
        assertEquals(BarContent.NORMAL, content(normal, on.copy(chosen = setOf("com.other.app"))))

    @Test fun desktopGetsNothing() {
        assertEquals(BarContent.NONE, content(null, on))
        assertFalse(isMappingAllowed(null, on))
    }

    @Test fun offMeansNothing() {
        assertEquals(BarContent.NONE, content(game, BarSettings()))
        assertFalse(isMappingAllowed(game, BarSettings()))
    }

    @Test fun lockedOrScreenOffGetsNothing() = assertEquals(BarContent.NONE, contentFor(game, on, isUsable = false))

    @Test fun gameSetToNormal() {
        val s = on.copy(kinds = mapOf(game.packageName to AppKind.NORMAL))
        assertEquals(BarContent.NORMAL, content(game, s))
        assertFalse(isMappingAllowed(game, s))
    }

    @Test fun normalAppSetToGame() {
        val s = on.copy(kinds = mapOf(normal.packageName to AppKind.GAME))
        assertEquals(BarContent.GAME_ALL, content(normal, s))
        assertTrue(isMappingAllowed(normal, s))
    }

    @Test fun automaticFollowsAndroid() =
        assertEquals(BarContent.GAME_ALL, content(game, on.copy(kinds = mapOf(game.packageName to AppKind.AUTO))))

    private val keys = listOf("temp", "cpu", "clock", "ram")

    @Test fun normalBarShowsTheChosenReadingsInOrder() =
        assertEquals(listOf(0, 1, 3), readingsFor(BarContent.NORMAL, isFolded = false, on, keys))
    @Test fun foldedBarHasNoReadings() = assertEquals(emptyList<Int>(), readingsFor(BarContent.NORMAL, isFolded = true, on, keys))
    @Test fun keysOnlyBarHasNoReadings() = assertEquals(emptyList<Int>(), readingsFor(BarContent.GAME_KEYS, isFolded = false, on, keys))
    @Test fun noBarHasNoReadings() = assertEquals(emptyList<Int>(), readingsFor(BarContent.NONE, isFolded = false, on, keys))

    // An app Android does not list as a game, with keys set up for it.
    private val mapped = normal.copy(hasProfile = true)

    @Test fun anAppWithKeysIsAGame() {
        assertEquals(BarContent.GAME_ALL, content(mapped, on))
        assertTrue(isMappingAllowed(mapped, on))
    }

    @Test fun normalSettingBeatsTheKeys() = assertFalse(isMappingAllowed(mapped, on.copy(kinds = mapOf(normal.packageName to AppKind.NORMAL))))

    @Test fun settingUpKeysMakesTheAppAGameTheBarIsMeantFor() {
        val before = on.copy(onlyChosen = true, kinds = mapOf(normal.packageName to AppKind.NORMAL))
        assertTrue(isMappingAllowed(mapped, before.withGame(normal.packageName)))
    }

    @Test fun settingUpKeysChangesNothingThatAlreadyWorks() = assertEquals(on, on.withGame(normal.packageName))
}
