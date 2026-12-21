package org.dessert86.gamebar.core

import org.junit.Assert.assertEquals
import org.junit.Test

class BarGeometryTest {
    @Test fun defaultPlaceIsTopCentre() = assertEquals(860 to 0, clampBar(0.5f, 0f, 200, 40, 1920, 1280))
    @Test fun farRightAndBottomStopAtTheEdges() = assertEquals(1720 to 1240, clampBar(2f, 2f, 200, 40, 1920, 1280))
    @Test fun farLeftAndTopStopAtTheEdges() = assertEquals(0 to 0, clampBar(-1f, -1f, 200, 40, 1920, 1280))
    @Test fun barWiderThanTheWindowStartsAtTheLeft() = assertEquals(0 to 0, clampBar(0.5f, 0f, 900, 40, 800, 600))

    @Test fun placeSavedOnALargeWindowStaysInsideASmallOne() {
        val (x, y) = clampBar(1f, 1f, 200, 40, 800, 600)
        assertEquals(600 to 560, x to y)
    }

    @Test fun pixelsBackToAPlace() {
        assertEquals(0.5f, placeOf(860, 0, 200, 40, 1920, 1280).first, 0.001f)
        assertEquals(1f, placeOf(5000, 5000, 200, 40, 1920, 1280).second, 0.001f)
        assertEquals(0f, placeOf(10, 10, 900, 40, 800, 600).first, 0.001f)
    }
}
