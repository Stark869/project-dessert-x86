package org.dessert86.gamebar.core

import org.junit.Assert.assertEquals
import org.junit.Test

class BarSettingsTest {
    @Test fun settingsSurviveSaving() {
        val s = BarSettings(
            isOn = true, onlyChosen = true, chosen = setOf("a.b", "gone.app"), kinds = mapOf("a.b" to AppKind.GAME, "gone.app" to AppKind.NORMAL),
            gameMode = GameMode.KEYS_ONLY, readings = setOf("fan", "watt"), intervalSeconds = 5, useRoot = true, systemColors = true,
            places = mapOf("a.b" to BarPlace(0.25f, 0.5f, isFolded = true)),
        )
        assertEquals(s, BarSettingsCodec.decode(BarSettingsCodec.encode(s)))
    }

    @Test fun defaultsSurviveSaving() = assertEquals(BarSettings(), BarSettingsCodec.decode(BarSettingsCodec.encode(BarSettings())))

    @Test fun noReadingsStayNoReadings() =
        assertEquals(emptySet<String>(), BarSettingsCodec.decode(BarSettingsCodec.encode(BarSettings(readings = emptySet()))).readings)

    @Test fun brokenFilesGiveTheDefaults() {
        for (text in listOf("", "{", "[]", "null", "{}")) assertEquals(text, BarSettings(), BarSettingsCodec.decode(text))
    }

    @Test fun wrongTypesGiveTheDefaultOfThatField() {
        val text = """{"on": true, "chosen": 7, "kinds": {"a.b": "WHAT"}, "gameMode": "WHAT", "places": {"a.b": 1}}"""
        assertEquals(BarSettings(isOn = true), BarSettingsCodec.decode(text))
    }

    @Test fun intervalStaysInRange() {
        assertEquals(1, BarSettingsCodec.decode("""{"interval": 0}""").intervalSeconds)
        assertEquals(15, BarSettingsCodec.decode("""{"interval": 99}""").intervalSeconds)
    }
}
