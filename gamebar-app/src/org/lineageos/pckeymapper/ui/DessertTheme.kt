package org.lineageos.pckeymapper.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

// Dessert Toolbox's scheme: the same hex values as updater-app/src/org/dessert86/updater/ui/M3Theme.java.
private val LIGHT = lightColorScheme(
    primary = Color(0xFF3D6A5B), onPrimary = Color(0xFFFFFFFF),
    primaryContainer = Color(0xFFD5E7D7), onPrimaryContainer = Color(0xFF0F2A22),
    secondary = Color(0xFF4A6463), secondaryContainer = Color(0xFFC9E3E2), onSecondaryContainer = Color(0xFF062020),
    surface = Color(0xFFFBFAF5), onSurface = Color(0xFF152928), onSurfaceVariant = Color(0xFF404A47),
    surfaceContainerLowest = Color(0xFFFFFFFF), surfaceContainerLow = Color(0xFFF5F4EE), surfaceContainer = Color(0xFFEFEEE7),
    surfaceContainerHigh = Color(0xFFE9E8E1), surfaceContainerHighest = Color(0xFFE3E3DB),
    background = Color(0xFFEFEEE7), onBackground = Color(0xFF152928),
    outline = Color(0xFF707A76), outlineVariant = Color(0xFFC0C9C4),
)

private val DARK = darkColorScheme(
    primary = Color(0xFFA3D0BE), onPrimary = Color(0xFF073729),
    primaryContainer = Color(0xFF254F42), onPrimaryContainer = Color(0xFFBFECD9),
    secondary = Color(0xFFB0CCCB), secondaryContainer = Color(0xFF334B4A), onSecondaryContainer = Color(0xFFCCE8E7),
    surface = Color(0xFF0F1514), onSurface = Color(0xFFDEE4E1), onSurfaceVariant = Color(0xFFBFC9C5),
    surfaceContainerLowest = Color(0xFF0A0F0E), surfaceContainerLow = Color(0xFF171D1C), surfaceContainer = Color(0xFF1B2120),
    surfaceContainerHigh = Color(0xFF252B2A), surfaceContainerHighest = Color(0xFF303635),
    background = Color(0xFF1B2120), onBackground = Color(0xFFDEE4E1),
    outline = Color(0xFF89938F), outlineVariant = Color(0xFF3F4946),
)

/**
 * Toolbox's colours, light or dark with the system; [systemColors] takes the wallpaper's instead, as Toolbox's "Use the system
 * colors" does. The Surface gives every Text outside a card the scheme's content colour.
 */
@Composable
fun DessertTheme(systemColors: Boolean, content: @Composable () -> Unit) {
    val isDark = isSystemInDarkTheme()
    val context = LocalContext.current
    val scheme = when {
        systemColors && isDark -> dynamicDarkColorScheme(context)
        systemColors -> dynamicLightColorScheme(context)
        isDark -> DARK
        else -> LIGHT
    }
    MaterialTheme(colorScheme = scheme) {
        Surface(Modifier.fillMaxSize(), color = scheme.surfaceContainer, contentColor = scheme.onSurface, content = content)
    }
}
