package org.lineageos.pcterminal.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import org.lineageos.pcterminal.R
import org.lineageos.pcterminal.TerminalUi
import org.lineageos.pcterminal.TerminalViewModel
import org.lineageos.pcterminal.core.Container
import org.lineageos.pcterminal.core.Features
import org.lineageos.pcterminal.core.FeaturesUpdate
import org.lineageos.pcterminal.core.Formats
import org.lineageos.pcterminal.core.UsbDevice
import org.lineageos.pcterminal.core.UsbDisk

/** The USB devices and drives that can be given to a container (README, "USB devices and drives"). */
@Composable
fun DevicesPage(ui: TerminalUi, viewModel: TerminalViewModel) {
    ErrorBanner(ui.error, viewModel::onErrorShown)
    Page {
        if (ui.containers.isEmpty()) item { DessertCard { Supporting(stringResource(R.string.devices_no_containers)) } }
        ui.features?.let { features -> item { FeaturesCard(features, viewModel) } }
        item { SectionHeader(stringResource(R.string.devices_usb_heading)) }
        if (ui.usbDevices.isEmpty()) item { EmptyRow(Icons.Outlined.Usb, stringResource(R.string.devices_empty)) }
        items(ui.usbDevices, key = { "usb-${it.bus}-${it.dev}" }) { UsbDeviceCard(it, ui, viewModel) }
        item { SectionHeader(stringResource(R.string.devices_drives_heading)) }
        if (ui.usbDisks.isEmpty()) item { EmptyRow(Icons.Outlined.Storage, stringResource(R.string.devices_drives_empty)) }
        items(ui.usbDisks, key = { "disk-${it.name}" }) { DiskCard(it, ui, viewModel) }
    }
}

@Composable
private fun Subtitle(text: String) = Supporting(text)

/** Nothing connected: a quiet row with the kind's icon. */
@Composable
private fun EmptyRow(icon: ImageVector, text: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Supporting(text)
    }
}

/** A device's or drive's top row: an icon avatar, its name and one line under it. */
@Composable
private fun DeviceHeader(icon: ImageVector, title: String, subtitle: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        IconAvatar(icon)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            Supporting(subtitle)
        }
    }
}

/** One button per container, each doing [onPick] with that container. */
@Composable
private fun ContainerButtons(containers: List<Container>, busy: Set<String>, label: Int, onPick: (String) -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        containers.forEach { container ->
            FilledTonalButton(onClick = { onPick(container.name) }, enabled = container.name !in busy) {
                Text(stringResource(label, container.name))
            }
        }
    }
}

@Composable
private fun UsbDeviceCard(device: UsbDevice, ui: TerminalUi, viewModel: TerminalViewModel) {
    DessertCard {
        DeviceHeader(Icons.Outlined.Usb, device.name, stringResource(R.string.device_ids, device.id, device.bus, device.dev))
        val holder = device.container
        when {
            holder != null -> {
                Subtitle(stringResource(R.string.device_shared, holder))
                OutlinedButton(onClick = { viewModel.unshareUsbDevice(holder, device) }, enabled = holder !in ui.busy) {
                    Text(stringResource(R.string.action_stop_sharing))
                }
            }
            device.isAndroidMounted -> Subtitle(stringResource(R.string.device_android_drive))
            else -> ContainerButtons(ui.containers, ui.busy, R.string.action_share_with) { viewModel.shareUsbDevice(it, device) }
        }
    }
}

@Composable
private fun DiskCard(disk: UsbDisk, ui: TerminalUi, viewModel: TerminalViewModel) {
    DessertCard {
        DeviceHeader(Icons.Outlined.Storage, disk.model.ifBlank { disk.name }, stringResource(R.string.disk_summary, disk.name, Formats.formatBytes(disk.bytes)))
        if (disk.partitions.isNotEmpty()) Subtitle(stringResource(R.string.disk_partitions, disk.partitions.joinToString(", ")))
        val holder = disk.container
        if (holder == null) {
            if (disk.isAndroidMounted) Subtitle(stringResource(R.string.disk_android))
            ContainerButtons(ui.containers, ui.busy, R.string.action_give_disk) { viewModel.giveDisk(it, disk) }
        } else {
            Subtitle(stringResource(R.string.disk_held, holder))
            OutlinedButton(onClick = { viewModel.takeDisk(holder, disk) }, enabled = holder !in ui.busy) {
                Text(stringResource(R.string.action_give_back))
            }
        }
    }
}

/** The switches of the containers: game controllers, KVM and the VPN (README, "Gamepads, KVM and the VPN"). */
@Composable
private fun FeaturesCard(features: Features, viewModel: TerminalViewModel) {
    DessertCard(isDense = true) {
        Eyebrow(stringResource(R.string.features_heading))
        FeatureRow(R.string.feature_gamepads, features.isGamepads, true) { viewModel.setFeatures(FeaturesUpdate(isGamepads = it)) }
        FeatureRow(R.string.feature_kvm, features.isKvm, features.isKvmAvailable) { viewModel.setFeatures(FeaturesUpdate(isKvm = it)) }
        if (!features.isKvmAvailable) Subtitle(stringResource(R.string.feature_kvm_missing))
        FeatureRow(R.string.feature_vpn, features.isVpnFollowed, true) { viewModel.setFeatures(FeaturesUpdate(isVpnFollowed = it)) }
        FeatureRow(R.string.feature_screen_reader, features.isScreenReader, true) { viewModel.setFeatures(FeaturesUpdate(isScreenReader = it)) }
    }
}

/** A setting row as the Updater's switch tile: the whole row toggles, 56dp tall. */
@Composable
private fun FeatureRow(label: Int, isOn: Boolean, isEnabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp)
            .toggleable(value = isOn, enabled = isEnabled, role = Role.Switch, onValueChange = onChange)
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(stringResource(label), Modifier.weight(1f).padding(end = 16.dp), style = MaterialTheme.typography.bodyLarge,
            color = if (isEnabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.38f))
        Switch(checked = isOn, onCheckedChange = null, enabled = isEnabled)
    }
}
