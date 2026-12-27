package org.lineageos.pcterminal.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import org.lineageos.pcterminal.Page
import org.lineageos.pcterminal.R
import org.lineageos.pcterminal.TerminalTab
import org.lineageos.pcterminal.TerminalUi
import org.lineageos.pcterminal.TerminalViewModel

/** The window: the terminal tabs, or the home, install, manage and devices pages under the Dessert top app bar. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TerminalApp(viewModel: TerminalViewModel) {
    val ui by viewModel.ui.collectAsStateWithLifecycle()
    val hasTabs = ui.tabs.items.isNotEmpty()
    BackHandler(enabled = ui.page in BACK_PAGES || (ui.page == Page.PICKER && hasTabs), onBack = viewModel::onBack)
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            if (ui.page == Page.TERMINAL) {
                TerminalBar(ui, viewModel)
                Box(Modifier.fillMaxSize()) { TerminalPage(ui, viewModel) }
            } else {
                // A new behaviour per page, so each page starts flat.
                val scroll = key(ui.page) { TopAppBarDefaults.pinnedScrollBehavior() }
                val onBack = viewModel::onBack.takeIf { ui.page in BACK_PAGES || (ui.page == Page.PICKER && hasTabs) }
                DessertTopBar(stringResource(PAGE_TITLES.getValue(ui.page)), scroll, onBack) { PageActions(ui, viewModel) }
                Box(Modifier.fillMaxSize().nestedScroll(scroll.nestedScrollConnection)) { PAGES.getValue(ui.page)(ui, viewModel) }
            }
        }
    }
}

private val BACK_PAGES = setOf(Page.INSTALL, Page.MANAGE, Page.DEVICES)

private val PAGE_TITLES = mapOf(
    Page.LOADING to R.string.app_name,
    Page.PICKER to R.string.app_name,
    Page.INSTALL to R.string.install_title,
    Page.MANAGE to R.string.manage_title,
    Page.DEVICES to R.string.devices_title,
)

private val PAGES: Map<Page, @Composable (TerminalUi, TerminalViewModel) -> Unit> = mapOf(
    Page.LOADING to { _, _ -> Loading() },
    Page.PICKER to { ui, vm -> PickerPage(ui, vm) },
    Page.INSTALL to { ui, vm -> InstallPage(ui, vm) },
    Page.MANAGE to { ui, vm -> ManagePage(ui, vm) },
    Page.DEVICES to { ui, vm -> DevicesPage(ui, vm) },
)

@Composable
private fun Loading() {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
}

/** The home page's actions: back to the open terminals, then the three other pages. */
@Composable
private fun PageActions(ui: TerminalUi, viewModel: TerminalViewModel) {
    if (ui.page != Page.PICKER) return
    if (ui.tabs.items.isNotEmpty()) {
        IconButton(onClick = { viewModel.selectTab(ui.tabs.selected.coerceAtLeast(0)) }) {
            Icon(Icons.Outlined.Terminal, stringResource(R.string.action_terminals))
        }
    }
    IconButton(onClick = viewModel::showDevices) { Icon(Icons.Outlined.Usb, stringResource(R.string.action_devices)) }
    IconButton(onClick = { viewModel.show(Page.MANAGE) }) { Icon(Icons.Outlined.Tune, stringResource(R.string.action_manage)) }
}

/** Over the terminal: home, the tabs, a new tab and the pages. */
@Composable
private fun TerminalBar(ui: TerminalUi, viewModel: TerminalViewModel) {
    Row(Modifier.fillMaxWidth().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { viewModel.show(Page.PICKER) }) { Icon(Icons.Outlined.Home, stringResource(R.string.action_home)) }
        Box(Modifier.weight(1f)) { if (ui.tabs.items.isNotEmpty()) TabStrip(ui, viewModel) }
        FilledTonalIconButton(onClick = viewModel::openNewTab) { Icon(Icons.Default.Add, stringResource(R.string.action_new_tab)) }
        IconButton(onClick = { viewModel.show(Page.MANAGE) }) { Icon(Icons.Outlined.Tune, stringResource(R.string.action_manage)) }
        IconButton(onClick = viewModel::showDevices) { Icon(Icons.Outlined.Usb, stringResource(R.string.action_devices)) }
    }
}

@Composable
private fun TabStrip(ui: TerminalUi, viewModel: TerminalViewModel) {
    val selected = ui.tabs.selected.coerceAtLeast(0)
    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        itemsIndexed(ui.tabs.items) { index, tab ->
            TabPill(tab, isSelected = index == selected, onSelect = { viewModel.selectTab(index) }, onClose = { viewModel.closeTab(tab) })
        }
    }
}

/** A tab as a pill: secondaryContainer when selected, a hairline otherwise; the shell's title, a close button. */
@Composable
private fun TabPill(tab: TerminalTab, isSelected: Boolean, onSelect: () -> Unit, onClose: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    val title = tab.session.title.ifBlank { tab.container }
    val label = if (tab.isRoot) stringResource(R.string.tab_root, title) else title
    Surface(
        onClick = onSelect,
        modifier = Modifier.height(40.dp).widthIn(max = 240.dp).semantics { selected = isSelected },
        shape = CircleShape,
        color = if (isSelected) scheme.secondaryContainer else Color.Transparent,
        contentColor = if (isSelected) scheme.onSecondaryContainer else scheme.onSurfaceVariant,
        border = if (isSelected) null else BorderStroke(1.dp, scheme.outlineVariant),
    ) {
        Row(Modifier.padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(label, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            IconButton(onClick = onClose, modifier = Modifier.size(32.dp)) {
                Icon(Icons.Default.Close, stringResource(R.string.action_close_tab), Modifier.size(18.dp))
            }
        }
    }
}

@Composable
private fun TerminalPage(ui: TerminalUi, viewModel: TerminalViewModel) {
    val tab = ui.tabs.current ?: return
    ErrorBanner(ui.error, viewModel::onErrorShown)
    TerminalView(
        tab,
        onSize = viewModel::onTerminalSize,
        onShortcut = { shortcut -> SHORTCUT_ACTIONS[shortcut]?.invoke(viewModel, tab) },
        // Project Dessert x86: the terminal as a panel (surfaceContainerLowest, the card corner and hairline), text inset from its edge.
        modifier = Modifier.padding(start = 8.dp, end = 8.dp, bottom = 8.dp)
            .clip(CardShape)
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, CardShape)
            .background(MaterialTheme.colorScheme.surfaceContainerLowest)
            .padding(horizontal = 12.dp, vertical = 8.dp),
    )
}

private val SHORTCUT_ACTIONS: Map<Shortcut, (TerminalViewModel, TerminalTab) -> Unit> = mapOf(
    Shortcut.NEW_TAB to { vm, _ -> vm.openNewTab() },
    Shortcut.CLOSE_TAB to { vm, tab -> vm.closeTab(tab) },
    Shortcut.NEXT_TAB to { vm, _ -> vm.selectNextTab() },
    Shortcut.PREVIOUS_TAB to { vm, _ -> vm.selectPreviousTab() },
)
