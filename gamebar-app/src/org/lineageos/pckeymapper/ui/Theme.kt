package org.lineageos.pckeymapper.ui

import android.content.Context
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext

private val SCHEMES: Map<Boolean, (Context) -> ColorScheme> = mapOf(
    false to ::dynamicLightColorScheme,
    true to ::dynamicDarkColorScheme,
)

/**
 * The system's wallpaper colors, light or dark with the system setting. The Surface gives every Text outside
 * a Card the scheme's content color; without it Compose falls back to black, unreadable on the dark background.
 */
@Composable
fun KeyMapperTheme(content: @Composable () -> Unit) {
    val scheme = SCHEMES.getValue(isSystemInDarkTheme())(LocalContext.current)
    MaterialTheme(colorScheme = scheme) {
        Surface(Modifier.fillMaxSize(), color = scheme.surfaceContainer, contentColor = scheme.onSurface, content = content)
    }
}
