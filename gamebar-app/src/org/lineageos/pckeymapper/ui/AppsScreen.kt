package org.lineageos.pckeymapper.ui

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FilterList
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.background
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.dessert86.gamebar.core.AppKind
import org.dessert86.gamebar.core.BarSettings
import org.lineageos.pckeymapper.R

/** An installed app with a launcher entry; [isListedAsGame] is Android's game category. */
data class InstalledApp(val packageName: String, val label: String, val isListedAsGame: Boolean)

/**
 * All apps or only the chosen ones, then every installed app with a box to choose it and Automatic, Game or Normal. Only installed
 * apps are listed, so a rule left behind by an uninstalled app never shows (it does nothing either: that app is never in front).
 */
@Composable
fun AppsScreen(apps: List<InstalledApp>, settings: BarSettings, onChange: ((BarSettings) -> BarSettings) -> Unit, onBack: () -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    val shown = remember(apps, query) { apps.filter { query.isBlank() || it.label.contains(query.trim(), ignoreCase = true) } }
    BoxWithConstraints(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        // The list takes the whole width, so it scrolls over the margins too.
        val margin = ((maxWidth - 760.dp) / 2).coerceAtLeast(0.dp) + PAGE_PADDING
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = margin, vertical = PAGE_PADDING)) {
            item { BackHeader(stringResource(R.string.apps_title), onBack) }
            item {
                SettingsSection(null) {
                    SwitchRow(Icons.Outlined.FilterList, R.string.only_chosen_title, R.string.only_chosen_summary, settings.onlyChosen) { on ->
                        onChange { it.copy(onlyChosen = on) }
                    }
                }
                Spacer(Modifier.height(16.dp))
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    leadingIcon = { Icon(Icons.Outlined.Search, contentDescription = null) },
                    placeholder = { Text(stringResource(R.string.search_apps)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(16.dp))
            }
            items(shown, key = { it.packageName }) { app -> AppRow(app, settings, onChange) }
        }
    }
}

/** One app: the box, its icon and name, then Automatic, Game or Normal; on a narrow window those go under the name. */
@Composable
private fun AppRow(app: InstalledApp, s: BarSettings, onChange: ((BarSettings) -> BarSettings) -> Unit) {
    val isChosen = app.packageName in s.chosen
    val kind = s.kinds[app.packageName] ?: AppKind.AUTO
    BoxWithConstraints(
        Modifier.fillMaxWidth().padding(vertical = 4.dp).clip(RowShape).background(MaterialTheme.colorScheme.surface)
            .padding(horizontal = 12.dp, vertical = 10.dp),
    ) {
        val isNarrow = maxWidth < NARROW_ROW
        Column {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(
                    checked = isChosen,
                    enabled = s.onlyChosen,
                    onCheckedChange = { on -> onChange { it.copy(chosen = if (on) it.chosen + app.packageName else it.chosen - app.packageName) } },
                )
                AppIcon(app.packageName, app.label)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(app.label, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        stringResource(if (isGameNow(app, kind)) R.string.kind_is_game else R.string.kind_is_normal),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (!isNarrow) {
                    Spacer(Modifier.width(8.dp))
                    KindButtons(app.packageName, kind, onChange)
                }
            }
            if (isNarrow) {
                Spacer(Modifier.height(8.dp))
                KindButtons(app.packageName, kind, onChange, Modifier.fillMaxWidth())
            }
        }
    }
}

@Composable
private fun KindButtons(packageName: String, kind: AppKind, onChange: ((BarSettings) -> BarSettings) -> Unit, modifier: Modifier = Modifier) {
    SingleChoiceSegmentedButtonRow(modifier) {
        KINDS.forEachIndexed { i, (value, label) ->
            SegmentedButton(
                selected = kind == value,
                onClick = { onChange { it.copy(kinds = if (value == AppKind.AUTO) it.kinds - packageName else it.kinds + (packageName to value)) } },
                shape = SegmentedButtonDefaults.itemShape(i, KINDS.size),
                icon = {},
            ) { Text(stringResource(label), maxLines = 1) }
        }
    }
}

private val NARROW_ROW = 560.dp

private fun isGameNow(app: InstalledApp, kind: AppKind) = when (kind) {
    AppKind.AUTO -> app.isListedAsGame
    AppKind.GAME -> true
    AppKind.NORMAL -> false
}

private val KINDS = listOf(AppKind.AUTO to R.string.kind_auto, AppKind.GAME to R.string.kind_game, AppKind.NORMAL to R.string.kind_normal)
