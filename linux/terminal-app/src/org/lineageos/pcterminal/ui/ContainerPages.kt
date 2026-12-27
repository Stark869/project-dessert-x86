package org.lineageos.pcterminal.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.outlined.Android
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Restore
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import android.net.Uri
import org.lineageos.pcterminal.BackupState
import org.lineageos.pcterminal.R
import org.lineageos.pcterminal.TerminalUi
import org.lineageos.pcterminal.TerminalViewModel
import org.lineageos.pcterminal.Usage
import org.lineageos.pcterminal.core.Container
import org.lineageos.pcterminal.core.ContainerError
import org.lineageos.pcterminal.core.ContainerState
import org.lineageos.pcterminal.core.Formats
import org.lineageos.pcterminal.core.Names

@Composable
fun ErrorBanner(error: ContainerError?, onDismiss: () -> Unit) {
    error ?: return
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_ok)) } },
        text = { Text(stringResource(findErrorText(error))) },
    )
}

/** A container's leading row: its distribution's avatar, its name and release, its state. */
@Composable
private fun ContainerHeader(container: Container) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        DistroAvatar(container.distro)
        Column(Modifier.weight(1f)) {
            Text(container.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Supporting(stringResource(R.string.container_release, container.distro, container.release))
        }
        StateBadge(container.state == ContainerState.RUNNING)
    }
}

// ---- home ------------------------------------------------------------------------------------

/** Home: a summary card, then one row per container to open its shell. */
@Composable
fun PickerPage(ui: TerminalUi, viewModel: TerminalViewModel) {
    ErrorBanner(ui.error, viewModel::onErrorShown)
    Page {
        item { DessertBanner(R.drawable.dessert_linux_header) }
        item { HomeHero(ui, viewModel) }
        if (ui.containers.isNotEmpty()) item { SectionHeader(stringResource(R.string.manage_title)) }
        items(ui.containers, key = { it.name }) { container ->
            val isBusy = container.name in ui.busy
            Surface(
                onClick = { viewModel.openShell(container.name, asRoot = false) },
                enabled = !isBusy,
                shape = CardShape,
                color = MaterialTheme.colorScheme.surfaceContainer,
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Row(Modifier.padding(start = 16.dp, end = 12.dp, top = 16.dp, bottom = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { ContainerHeader(container) }
                    Icon(
                        Icons.AutoMirrored.Outlined.ArrowForward, stringResource(R.string.action_open),
                        Modifier.padding(start = 12.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        if (ui.canOpenAndroidShell) {
            item {
                OutlinedButton(onClick = viewModel::openAndroidShell) {
                    Icon(Icons.Outlined.Android, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.action_android_shell))
                }
            }
        }
    }
}

/** The top of home: what this is, how many containers run, and the way to add one. */
@Composable
private fun HomeHero(ui: TerminalUi, viewModel: TerminalViewModel) {
    val scheme = MaterialTheme.colorScheme
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(28.dp), color = scheme.primaryContainer, contentColor = scheme.onPrimaryContainer) {
        Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Outlined.Terminal, null, Modifier.size(32.dp))
            val running = ui.containers.count { it.state == ContainerState.RUNNING }
            Text(
                if (ui.containers.isEmpty()) stringResource(R.string.home_empty_title)
                else pluralStringResource(R.plurals.home_count, ui.containers.size, ui.containers.size),
                style = MaterialTheme.typography.headlineSmall,
            )
            Text(
                if (ui.containers.isEmpty()) stringResource(R.string.home_empty_text)
                else stringResource(R.string.home_running, running, ui.containers.size),
                style = MaterialTheme.typography.bodyMedium,
            )
            Spacer(Modifier.height(4.dp))
            Button(onClick = viewModel::showInstall) {
                Icon(Icons.Outlined.Download, null, Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.action_install))
            }
        }
    }
}

// ---- manage ----------------------------------------------------------------------------------

private sealed interface Dialog {
    data class Delete(val name: String) : Dialog
    data class Rename(val name: String) : Dialog
    data class Restore(val source: Uri, val suggested: String) : Dialog
}

@Composable
fun ManagePage(ui: TerminalUi, viewModel: TerminalViewModel) {
    var dialog by remember { mutableStateOf<Dialog?>(null) }
    var exporting by remember { mutableStateOf<String?>(null) }
    val exportLauncher = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(BACKUP_MIME)) { uri ->
        val name = exporting
        exporting = null
        if (uri != null && name != null) viewModel.exportContainer(name, uri)
    }
    val restoreLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        uri?.let { dialog = Dialog.Restore(it, suggestRestoreName(it)) }
    }
    ErrorBanner(ui.error, viewModel::onErrorShown)
    Page {
        if (ui.containers.isEmpty()) item { DessertCard { Supporting(stringResource(R.string.manage_empty)) } }
        items(ui.containers, key = { it.name }) { container ->
            ManageCard(
                container, ui.usage[container.name], container.name in ui.busy || ui.backup != null, viewModel, onDialog = { dialog = it },
                onBackup = {
                    exporting = container.name
                    exportLauncher.launch(buildBackupFileName(container.name))
                },
            )
        }
        item {
            FilledTonalButton(onClick = { restoreLauncher.launch(arrayOf("*/*")) }, enabled = ui.backup == null) {
                Icon(Icons.Outlined.Restore, null, Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.action_restore))
            }
        }
    }
    ui.backup?.let { BackupDialog(it, onCancel = viewModel::cancelBackup) }
    when (val d = dialog) {
        is Dialog.Delete -> DeleteDialog(d.name, onConfirm = { viewModel.delete(d.name) }, onDismiss = { dialog = null })
        is Dialog.Rename -> RenameDialog(d.name, ui, onConfirm = { viewModel.rename(d.name, it) }, onDismiss = { dialog = null })
        is Dialog.Restore -> RestoreDialog(d, ui, onConfirm = { viewModel.importContainer(d.source, it) }, onDismiss = { dialog = null })
        null -> Unit
    }
}

@Composable
private fun ManageCard(
    container: Container,
    usage: Usage?,
    isBusy: Boolean,
    viewModel: TerminalViewModel,
    onDialog: (Dialog) -> Unit,
    onBackup: () -> Unit,
) {
    val isRunning = container.state == ContainerState.RUNNING
    DessertCard {
        ContainerHeader(container)
        usage?.let { UsageTiles(it) }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FlowRow(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { viewModel.openShell(container.name, asRoot = false) }, enabled = !isBusy) { Text(stringResource(R.string.action_open)) }
                FilledTonalButton(onClick = { viewModel.openShell(container.name, asRoot = true) }, enabled = !isBusy) {
                    Text(stringResource(R.string.action_open_root))
                }
                val toggle = if (isRunning) viewModel::stop else viewModel::start
                OutlinedButton(onClick = { toggle(container.name) }, enabled = !isBusy) {
                    Text(stringResource(if (isRunning) R.string.action_stop else R.string.action_start))
                }
            }
            MoreMenu(isBusy, isRunning, onRename = { onDialog(Dialog.Rename(container.name)) }, onBackup = onBackup,
                onDelete = { onDialog(Dialog.Delete(container.name)) })
        }
    }
}

/** The rarer actions of a container behind a "more" button: rename and back up (stopped only), delete. */
@Composable
private fun MoreMenu(isBusy: Boolean, isRunning: Boolean, onRename: () -> Unit, onBackup: () -> Unit, onDelete: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { isOpen = true }, enabled = !isBusy) { Icon(Icons.Default.MoreVert, stringResource(R.string.action_more)) }
        DropdownMenu(expanded = isOpen, onDismissRequest = { isOpen = false }) {
            val pick = { run: () -> Unit -> { isOpen = false; run() } }
            DropdownMenuItem(
                text = { Text(stringResource(R.string.action_rename)) }, onClick = pick(onRename), enabled = !isRunning,
                leadingIcon = { Icon(Icons.Outlined.Edit, null) },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.action_backup)) }, onClick = pick(onBackup), enabled = !isRunning,
                leadingIcon = { Icon(Icons.Outlined.Archive, null) },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.action_delete), color = MaterialTheme.colorScheme.error) }, onClick = pick(onDelete),
                leadingIcon = { Icon(Icons.Outlined.Delete, null, tint = MaterialTheme.colorScheme.error) },
            )
        }
    }
}

private const val BACKUP_MIME = "application/zstd"
private const val BACKUP_EXTENSION = ".tar.zst"
private const val NAME_LENGTH_MAX = 31

private fun buildBackupFileName(container: String) = container + "-" + SimpleDateFormat("yyyyMMdd", Locale.US).format(Date()) + BACKUP_EXTENSION

/** A container name from the file's own: the date and the extension off, anything a name cannot hold made a hyphen. */
private fun suggestRestoreName(uri: Uri): String {
    val file = uri.lastPathSegment.orEmpty().substringAfterLast('/').removeSuffix(BACKUP_EXTENSION)
    return file.replace(Regex("-\\d{8}$"), "").lowercase(Locale.ROOT).replace(Regex("[^a-z0-9-]+"), "-").trim('-').take(NAME_LENGTH_MAX)
}

@Composable
private fun BackupDialog(backup: BackupState, onCancel: () -> Unit) {
    val title = if (backup.isExport) stringResource(R.string.backup_running_title, backup.container.orEmpty()) else stringResource(R.string.restore_running_title)
    AlertDialog(
        onDismissRequest = {},
        title = { Text(title) },
        text = { Text(stringResource(R.string.backup_progress, Formats.formatBytes(backup.bytes), backup.files.toInt())) },
        confirmButton = { TextButton(onClick = onCancel) { Text(stringResource(R.string.action_cancel)) } },
    )
}

@Composable
private fun RestoreDialog(dialog: Dialog.Restore, ui: TerminalUi, onConfirm: (String) -> Unit, onDismiss: () -> Unit) {
    var text by remember { mutableStateOf(dialog.suggested) }
    val problem = findNameProblem(text, ui.containers.map { it.name }.toSet())
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.restore_title)) },
        text = {
            OutlinedTextField(
                value = text,
                onValueChange = { text = it },
                label = { Text(stringResource(R.string.install_name_label)) },
                isError = problem != null,
                supportingText = { problem?.let { Text(stringResource(it)) } },
                singleLine = true,
            )
        },
        confirmButton = {
            TextButton(enabled = problem == null, onClick = {
                onConfirm(text)
                onDismiss()
            }) { Text(stringResource(R.string.action_restore)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } },
    )
}

/** Memory, CPU, processes and disk as four small tiles (what the daemon reports). */
@Composable
private fun UsageTiles(usage: Usage) {
    val tiles = listOfNotNull(
        usage.memoryBytes?.let { R.string.stats_memory_label to Formats.formatBytes(it) },
        usage.cpuPercent?.let { R.string.stats_cpu_label to String.format(Locale.getDefault(), "%.0f%%", it) },
        usage.pids?.let { R.string.stats_processes_label to it.toString() },
        usage.diskBytes?.let { R.string.stats_disk_label to Formats.formatBytes(it) },
    )
    if (tiles.isEmpty()) return
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        tiles.forEach { (label, value) -> StatTile(stringResource(label), value, Modifier.weight(1f)) }
    }
}

@Composable
private fun DeleteDialog(name: String, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        icon = { Icon(Icons.Outlined.Delete, null) },
        title = { Text(stringResource(R.string.delete_title, name)) },
        text = { Text(stringResource(R.string.delete_text)) },
        confirmButton = {
            Button(onClick = {
                onConfirm()
                onDismiss()
            }, colors = dangerButtonColors()) { Text(stringResource(R.string.action_delete)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } },
    )
}

@Composable
private fun RenameDialog(name: String, ui: TerminalUi, onConfirm: (String) -> Unit, onDismiss: () -> Unit) {
    var text by remember { mutableStateOf(name) }
    val problem = findNameProblem(text, ui.containers.map { it.name }.toSet() - name)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.rename_title, name)) },
        text = {
            OutlinedTextField(
                value = text,
                onValueChange = { text = it },
                label = { Text(stringResource(R.string.install_name_label)) },
                isError = problem != null,
                supportingText = { problem?.let { Text(stringResource(it)) } },
                singleLine = true,
            )
        },
        confirmButton = {
            TextButton(enabled = problem == null && text != name, onClick = {
                onConfirm(text)
                onDismiss()
            }) { Text(stringResource(R.string.action_rename)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } },
    )
}

/** Rules a new container name must pass, with what to say when it does not. */
private val NAME_RULES: List<Pair<(String, Set<String>) -> Boolean, Int>> = listOf(
    { name: String, _: Set<String> -> Names.isValidContainerName(name) } to R.string.error_bad_name,
    { name: String, taken: Set<String> -> name !in taken } to R.string.error_exists,
)

/** Why a container name cannot be used, or null. */
fun findNameProblem(name: String, taken: Set<String>): Int? = NAME_RULES.firstOrNull { (passes, _) -> !passes(name, taken) }?.second
