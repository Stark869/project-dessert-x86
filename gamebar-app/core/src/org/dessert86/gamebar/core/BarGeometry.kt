package org.dessert86.gamebar.core

/**
 * The bar's top-left corner inside a window, in pixels from the window's corner. [x] and [y] are fractions of the free room (0 = left or
 * top, 1 = right or bottom), so a place saved in a large window stays on screen in a smaller one. A bar larger than the window starts at 0.
 */
fun clampBar(x: Float, y: Float, barW: Int, barH: Int, winW: Int, winH: Int): Pair<Int, Int> {
    val roomX = (winW - barW).coerceAtLeast(0)
    val roomY = (winH - barH).coerceAtLeast(0)
    return Math.round(x.coerceIn(0f, 1f) * roomX) to Math.round(y.coerceIn(0f, 1f) * roomY)
}

/** The other way: a corner in pixels from the window's corner, as fractions of the free room. */
fun placeOf(left: Int, top: Int, barW: Int, barH: Int, winW: Int, winH: Int): Pair<Float, Float> {
    fun fraction(at: Int, room: Int) = if (room <= 0) 0f else (at.toFloat() / room).coerceIn(0f, 1f)
    return fraction(left, winW - barW) to fraction(top, winH - barH)
}

/** A window's title bar in pixels: how high it is and how wide the minimize, maximize and close buttons at its right end are. */
data class TitleBar(val height: Int, val buttonsWidth: Int)

/** Like [clampBar], but a bar nobody has moved goes below the title bar when it would cover the window buttons. */
fun barCorner(place: BarPlace, barW: Int, barH: Int, winW: Int, winH: Int, title: TitleBar): Pair<Int, Int> {
    val corner = clampBar(place.x, place.y, barW, barH, winW, winH)
    val isUnmoved = place.x == 0.5f && place.y == 0f
    val coversButtons = corner.first + barW > winW - title.buttonsWidth
    return if (isUnmoved && coversButtons) corner.first to title.height else corner
}

/** Where a hint of [height] that wants to be at [top] goes: there, or [gap] below the [bar] when it would cover it. */
fun hintTop(top: Int, height: Int, bar: IntRange?, gap: Int): Int =
    if (bar != null && top <= bar.last && top + height >= bar.first) bar.last + gap else top
