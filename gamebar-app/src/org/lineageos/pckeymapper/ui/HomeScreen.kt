package org.lineageos.pckeymapper.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.selection.selectable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.filled.SportsEsports
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.Security
import androidx.compose.material.icons.outlined.SportsEsports
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.ViewWeek
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.dessertbar.monitor.MonitorBridge
import org.dessert86.gamebar.core.BarSettings
import org.dessert86.gamebar.core.GameMode
import org.dessert86.gamebar.helper.HelperState
import org.lineageos.pckeymapper.R

/** What is missing for the bar and the game keys, most important first. */
enum class Missing { SERVICE, HELPER, OLD_HELPER }

fun missingOf(isOn: Boolean, isServiceOn: Boolean, helper: HelperState): List<Missing> = buildList {
    if (isOn && !isServiceOn) add(Missing.SERVICE)
    if (helper == HelperState.MISSING) add(Missing.HELPER)
    if (helper == HelperState.OLD_VERSION) add(Missing.OLD_HELPER)
}

@Composable
fun HomeScreen(
    settings: BarSettings,
    isServiceOn: Boolean,
    helper: HelperState,
    onMasterChange: (Boolean) -> Unit,
    onFixService: () -> Unit,
    onChange: ((BarSettings) -> BarSettings) -> Unit,
    onOpenApps: () -> Unit,
    onOpenGameKeys: () -> Unit,
) {
    PageColumn {
        Image(
            painterResource(R.drawable.gamebar_header),
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxWidth().heightIn(max = 260.dp).aspectRatio(1344f / 756f, matchHeightConstraintsFirst = true)
                .clip(PanelShape).align(Alignment.CenterHorizontally),
        )
        Spacer(Modifier.height(20.dp))
        StatusCard(settings.isOn, missingOf(settings.isOn, isServiceOn, helper), onMasterChange, onFixService)
        Spacer(Modifier.height(20.dp))
        SettingsSection(stringResource(R.string.in_games_title)) {
            ModeRow(R.string.mode_everything, R.string.mode_everything_summary, settings.gameMode == GameMode.EVERYTHING) {
                onChange { it.copy(gameMode = GameMode.EVERYTHING) }
            }
            RowDivider()
            ModeRow(R.string.mode_keys_only, R.string.mode_keys_only_summary, settings.gameMode == GameMode.KEYS_ONLY) {
                onChange { it.copy(gameMode = GameMode.KEYS_ONLY) }
            }
        }
        Spacer(Modifier.height(20.dp))
        BarSection(settings, onChange)
        Spacer(Modifier.height(20.dp))
        SettingsSection(null) {
            LinkRow(Icons.Outlined.Apps, R.string.apps_title, appsSummary(settings), onOpenApps)
            RowDivider()
            LinkRow(Icons.Outlined.Keyboard, R.string.game_keys_title, stringResource(R.string.game_keys_summary), onOpenGameKeys)
        }
    }
}

@Composable
private fun appsSummary(s: BarSettings) =
    if (s.onlyChosen) stringResource(R.string.apps_only_chosen_count, s.chosen.size) else stringResource(R.string.apps_all)

/** The master switch, large like Toolbox's status card, and under it what is missing with the one button that fixes it. */
@Composable
private fun StatusCard(isOn: Boolean, missing: List<Missing>, onChange: (Boolean) -> Unit, onFixService: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val container by animateColorAsState(if (isOn) colors.primaryContainer else colors.surface, label = "statusContainer")
    val content by animateColorAsState(if (isOn) colors.onPrimaryContainer else colors.onSurface, label = "statusContent")
    Surface(onClick = { onChange(!isOn) }, modifier = Modifier.fillMaxWidth(), shape = PanelShape, color = container, contentColor = content) {
        Column(Modifier.padding(24.dp).animateContentSize()) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconBadge(
                    if (isOn) Icons.Filled.SportsEsports else Icons.Outlined.SportsEsports,
                    size = 56.dp,
                    shape = RoundedCornerShape(18.dp),
                    container = if (isOn) colors.primary else colors.secondaryContainer,
                    content = if (isOn) colors.onPrimary else colors.onSecondaryContainer,
                )
                Spacer(Modifier.width(18.dp))
                Column(Modifier.weight(1f)) {
                    Text(stringResource(R.string.master_title), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                    Text(
                        stringResource(if (isOn) R.string.master_on else R.string.master_off),
                        style = MaterialTheme.typography.bodyMedium,
                        color = content.copy(alpha = 0.85f),
                    )
                }
                Switch(checked = isOn, onCheckedChange = onChange)
            }
            missing.forEach { item ->
                Spacer(Modifier.height(16.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Info, contentDescription = null, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(12.dp))
                    Text(stringResource(item.text), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                    if (item == Missing.SERVICE) {
                        Spacer(Modifier.width(12.dp))
                        FilledTonalButton(onClick = onFixService) { Text(stringResource(R.string.fix_service)) }
                    }
                }
            }
        }
    }
}

private val Missing.text: Int
    get() = when (this) {
        Missing.SERVICE -> R.string.missing_service
        Missing.HELPER -> R.string.bar_needs_helper
        Missing.OLD_HELPER -> R.string.missing_old_helper
    }

@Composable
private fun ModeRow(title: Int, summary: Int, isSelected: Boolean, onClick: () -> Unit) {
    SettingRow(
        if (title == R.string.mode_everything) Icons.Outlined.ViewWeek else Icons.Outlined.Keyboard,
        stringResource(title),
        stringResource(summary),
        onClick = onClick,
        modifier = Modifier.selectable(isSelected, role = Role.RadioButton, onClick = onClick),
    ) {
        RadioButton(selected = isSelected, onClick = null)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun BarSection(s: BarSettings, onChange: ((BarSettings) -> BarSettings) -> Unit) {
    val context = LocalContext.current
    SettingsSection(stringResource(R.string.bar_title)) {
        SettingRow(Icons.Outlined.Tune, stringResource(R.string.readings_title), stringResource(R.string.readings_summary), onClick = null, supporting = {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                MonitorBridge.KEYS.forEachIndexed { i, key ->
                    val isShown = key in s.readings
                    FilterChip(
                        selected = isShown,
                        onClick = { onChange { it.copy(readings = if (isShown) it.readings - key else it.readings + key) } },
                        label = { Text(MonitorBridge.title(context, i)) },
                    )
                }
            }
        })
        RowDivider()
        SettingRow(
            Icons.Outlined.Timer,
            stringResource(R.string.interval_title),
            stringResource(R.string.interval_value, s.intervalSeconds),
            onClick = null,
            supporting = {
                Slider(
                    value = s.intervalSeconds.toFloat(),
                    onValueChange = { v -> onChange { it.copy(intervalSeconds = Math.round(v)) } },
                    valueRange = BarSettings.INTERVALS.first.toFloat()..BarSettings.INTERVALS.last.toFloat(),
                    steps = BarSettings.INTERVALS.last - BarSettings.INTERVALS.first - 1,
                )
            },
        )
        RowDivider()
        SwitchRow(Icons.Outlined.Security, R.string.gb_root_title, R.string.root_summary, s.useRoot) { on -> onChange { it.copy(useRoot = on) } }
        RowDivider()
        SwitchRow(Icons.Outlined.Palette, R.string.system_colors_title, R.string.system_colors_summary, s.systemColors) { on ->
            onChange { it.copy(systemColors = on) }
        }
    }
}

@Composable
fun SwitchRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: Int, summary: Int, isOn: Boolean, onChange: (Boolean) -> Unit) {
    SettingRow(icon, stringResource(title), stringResource(summary), onClick = { onChange(!isOn) }) {
        Switch(checked = isOn, onCheckedChange = onChange)
    }
}

@Composable
private fun LinkRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: Int, summary: String, onClick: () -> Unit) {
    SettingRow(icon, stringResource(title), summary, onClick = onClick) {
        Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, contentDescription = null)
    }
}

/** Shown once, before the switch first turns the service on: what it sees and what it does with it. */
@Composable
fun ExplainDialog(onAccept: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        icon = { Icon(Icons.Outlined.Security, contentDescription = null) },
        title = { Text(stringResource(R.string.explain_title)) },
        text = { Text(stringResource(R.string.explain_text)) },
        confirmButton = { TextButton(onClick = onAccept) { Text(stringResource(R.string.explain_accept)) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}
