// Project Dessert x86: the look of Dessert Linux, the same Material 3 language as the Dessert Toolbox (updater-app/src/.../ui/M3.java):
// cards on surfaceContainer with an outlineVariant hairline and 20dp corners, 24dp inside; pill buttons; 8dp status
// badges with static success colours; a 64dp top app bar on surface that takes surfaceContainer once the page scrolls;
// 16dp window margins (24dp from 600dp), content at most 840dp wide.
package org.lineageos.pcterminal.ui

import androidx.compose.foundation.BorderStroke
import androidx.annotation.DrawableRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.height
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.TopAppBarScrollBehavior
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.lineageos.pcterminal.R

/** The Updater's card corner (MD3 large-increased). */
val CardShape = RoundedCornerShape(20.dp)
private val BadgeShape = RoundedCornerShape(8.dp)
private val PAGE_MAX_WIDTH = 840.dp

/** Success keeps its meaning on any wallpaper: static, as the Updater's M3Theme.successContainer. */
private data class StatusColors(val container: Color, val content: Color)

@Composable
private fun successColors() =
    if (isSystemInDarkTheme()) StatusColors(Color(0xFF0F5223), Color(0xFFC4EED0)) else StatusColors(Color(0xFFC4EED0), Color(0xFF00210B))

/** A Dessert card: surfaceContainer, 1dp outlineVariant, 20dp corners, 24dp padding (16 when [isDense]). */
@Composable
fun DessertCard(modifier: Modifier = Modifier, isDense: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    Surface(
        modifier.fillMaxWidth(),
        shape = CardShape,
        color = MaterialTheme.colorScheme.surfaceContainer,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
    ) {
        Column(Modifier.padding(if (isDense) 16.dp else 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
    }
}

/** A card's short label above its title: labelLarge in primary (the Updater's "eyebrow"). */
@Composable
fun Eyebrow(text: String) {
    Text(text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
}

/** A section's heading between cards: titleSmall in primary, marked as a heading for TalkBack. */
@Composable
fun SectionHeader(text: String) {
    Text(
        text,
        Modifier.padding(start = 4.dp, top = 8.dp).semantics { heading() },
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
    )
}

/** Lower-emphasis supporting text. */
@Composable
fun Supporting(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** A container's state as the Updater's badge: running in the success colours with a check, stopped neutral. */
@Composable
fun StateBadge(isRunning: Boolean) {
    val label = stringResource(if (isRunning) R.string.state_running else R.string.state_stopped)
    val colors = if (isRunning) successColors()
    else StatusColors(MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.onSurfaceVariant)
    Row(
        Modifier.background(colors.container, BadgeShape).padding(start = if (isRunning) 8.dp else 12.dp, end = 12.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (isRunning) Icon(Icons.Default.CheckCircle, null, Modifier.size(16.dp), tint = colors.content)
        Text(label, style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Medium), color = colors.content)
    }
}

/** A round mark for a distribution: its initial on one of the three tonal containers, the same one for the same name. */
@Composable
fun DistroAvatar(distro: String, size: Dp = 40.dp) {
    val scheme = MaterialTheme.colorScheme
    val pairs = listOf(
        scheme.primaryContainer to scheme.onPrimaryContainer,
        scheme.secondaryContainer to scheme.onSecondaryContainer,
        scheme.tertiaryContainer to scheme.onTertiaryContainer,
    )
    val (bg, fg) = pairs[Math.floorMod(distro.lowercase().hashCode(), pairs.size)]
    Box(Modifier.size(size).background(bg, CircleShape), contentAlignment = Alignment.Center) {
        Text(
            distro.trim().take(1).uppercase(),
            style = if (size >= 48.dp) MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleMedium,
            color = fg,
        )
    }
}

/** A leading icon in a tonal circle, for rows that are not a distribution (devices, drives). */
@Composable
fun IconAvatar(icon: ImageVector) {
    Box(Modifier.size(40.dp).background(MaterialTheme.colorScheme.secondaryContainer, CircleShape), contentAlignment = Alignment.Center) {
        Icon(icon, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSecondaryContainer)
    }
}

/** A small figure with its label (usage of a container): labelSmall over titleSmall, on surfaceContainerHigh. */
@Composable
fun StatTile(label: String, value: String, modifier: Modifier = Modifier) {
    Column(
        modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(12.dp)).padding(horizontal = 12.dp, vertical = 8.dp),
    ) {
        Text(label, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
        Text(value, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** The Updater's danger button: errorContainer fill. */
@Composable
fun dangerButtonColors() = ButtonDefaults.buttonColors(
    containerColor = MaterialTheme.colorScheme.errorContainer,
    contentColor = MaterialTheme.colorScheme.onErrorContainer,
)

/** The page's scrolling column: window margins (16dp, 24dp from 600dp), centred, at most 840dp, 12dp between items. */
@Composable
fun Page(modifier: Modifier = Modifier, content: LazyListScope.() -> Unit) {
    BoxWithConstraints(modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val margin = if (maxWidth >= 600.dp) 24.dp else 16.dp
        LazyColumn(
            Modifier.widthIn(max = PAGE_MAX_WIDTH + margin * 2).fillMaxWidth(),
            contentPadding = PaddingValues(start = margin, end = margin, top = 8.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
            content = content,
        )
    }
}

/**
 * The Project Dessert banner at the top of a page, as in the Updater (ui/M3.banner there): full width, centre-cropped to 3.8:1 on
 * wide windows (840dp+, at most 220dp high) or 2.3:1 (at most 170dp), rounded like the cards, decorative (no description).
 */
@Composable
fun DessertBanner(@DrawableRes image: Int) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val wide = LocalConfiguration.current.screenWidthDp >= 840
        val height = minOf(maxWidth / (if (wide) 3.8f else 2.3f), if (wide) 220.dp else 170.dp)
        Image(
            painterResource(image), contentDescription = null, contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxWidth().height(height).clip(CardShape)
                .background(MaterialTheme.colorScheme.surfaceContainerLow)
                .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CardShape),
        )
    }
}

/** The Updater's small top app bar: 64dp, titleLarge, surface, surfaceContainer once the content scrolls under it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DessertTopBar(
    title: String,
    scrollBehavior: TopAppBarScrollBehavior,
    onBack: (() -> Unit)? = null,
    actions: @Composable () -> Unit = {},
) {
    TopAppBar(
        title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        navigationIcon = {
            if (onBack != null) {
                IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.action_back)) }
            }
        },
        actions = { actions() },
        colors = TopAppBarDefaults.topAppBarColors(
            containerColor = MaterialTheme.colorScheme.surface,
            scrolledContainerColor = MaterialTheme.colorScheme.surfaceContainer,
        ),
        scrollBehavior = scrollBehavior,
    )
}

/** Space that pushes what follows to the row's end. */
@Composable
fun androidx.compose.foundation.layout.RowScope.Fill() = Spacer(Modifier.weight(1f))
