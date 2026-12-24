package org.lineageos.pckeymapper

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.dessert86.gamebar.BarSettingsStore
import org.dessert86.gamebar.core.withGame
import org.dessert86.gamebar.helper.HelperClient
import org.dessert86.gamebar.helper.HelperState
import org.lineageos.pckeymapper.core.Profile
import org.lineageos.pckeymapper.ui.AppsScreen
import org.lineageos.pckeymapper.ui.DessertTheme
import org.lineageos.pckeymapper.ui.ExplainDialog
import org.lineageos.pckeymapper.ui.GameChoice
import org.lineageos.pckeymapper.ui.GameKeysScreen
import org.lineageos.pckeymapper.ui.HomeScreen
import org.lineageos.pckeymapper.ui.InstalledApp

private enum class Page { HOME, APPS, GAME_KEYS }

class MainActivity : ComponentActivity() {
    private val store by lazy { KeyMapperStore.get(this) }
    private val barStore by lazy { BarSettingsStore.get(this) }
    private val port by lazy { HelperClient.get(this) }
    private val prefs by lazy { getSharedPreferences("app", MODE_PRIVATE) }
    private var exportPackage: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        setContent {
            val settings by barStore.settings.collectAsState()
            DessertTheme(settings.systemColors) { Root() }
        }
    }

    @Composable
    private fun Root() {
        val settings by barStore.settings.collectAsState()
        val helper by port.state.collectAsState()
        var page by rememberSaveable { mutableStateOf(Page.HOME) }
        var isServiceOn by remember { mutableStateOf(ServiceEnabler.isEnabled(this)) }
        var isExplaining by remember { mutableStateOf(false) }
        var editAfterExplaining by remember { mutableStateOf<Profile?>(null) }
        // The helper, Android's own page or a crash can switch the service at any moment: follow the setting itself.
        DisposableEffect(Unit) {
            val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
                override fun onChange(selfChange: Boolean) {
                    isServiceOn = ServiceEnabler.isEnabled(this@MainActivity)
                }
            }
            contentResolver.registerContentObserver(Settings.Secure.getUriFor(Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES), false, observer)
            isServiceOn = ServiceEnabler.isEnabled(this@MainActivity)
            onDispose { contentResolver.unregisterContentObserver(observer) }
        }
        BackHandler(page != Page.HOME) { page = Page.HOME }
        val exporter = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { it?.let(::writeExport) }
        val importer = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { it?.let(::readImport) }

        when (page) {
            Page.HOME -> HomeScreen(
                settings = settings,
                isServiceOn = isServiceOn,
                helper = helper,
                onMasterChange = { on ->
                    if (on && !prefs.getBoolean(KEY_EXPLAINED, false)) isExplaining = true else isServiceOn = setMaster(on)
                },
                onFixService = { isServiceOn = turnServiceOn() },
                onChange = barStore::update,
                onOpenApps = { page = Page.APPS },
                onOpenGameKeys = { page = Page.GAME_KEYS },
            )
            Page.APPS -> {
                var apps by remember { mutableStateOf(emptyList<InstalledApp>()) }
                LaunchedEffect(Unit) { apps = withContext(Dispatchers.IO) { installedApps() } }
                AppsScreen(apps, settings, barStore::update, onBack = { page = Page.HOME })
            }
            Page.GAME_KEYS -> GameKeysScreen(
                store = store,
                labels = BindingLabels(this),
                findGames = ::findLaunchableGames,
                onEdit = { profile ->
                    val isExplained = prefs.getBoolean(KEY_EXPLAINED, false)
                    if (isExplained) openEditorOver(profile) else { editAfterExplaining = profile; isExplaining = true }
                },
                onExport = { packageName ->
                    exportPackage = packageName
                    exporter.launch("$packageName.keymap.json")
                },
                onImport = { importer.launch(arrayOf("application/json", "application/octet-stream", "text/plain")) },
                onBack = { page = Page.HOME },
            )
        }
        if (isExplaining) {
            ExplainDialog(
                onAccept = {
                    isExplaining = false
                    prefs.edit().putBoolean(KEY_EXPLAINED, true).apply()
                    isServiceOn = setMaster(true)
                    editAfterExplaining?.let(::openEditorOver)
                    editAfterExplaining = null
                },
                onDismiss = { isExplaining = false; editAfterExplaining = null },
            )
        }
    }

    /** The master switch: on turns the service on too; off leaves nothing running that watches the keyboard. */
    private fun setMaster(on: Boolean): Boolean {
        barStore.update { it.copy(isOn = on) }
        if (on) return turnServiceOn()
        if (port.state.value == HelperState.CONNECTED) ServiceEnabler.disable(port)
        return ServiceEnabler.isEnabled(this)
    }

    /** Through the helper when it is there; otherwise Android's own page, where the person switches it on. */
    private fun turnServiceOn(): Boolean {
        if (ServiceEnabler.isEnabled(this)) return true
        if (port.state.value == HelperState.CONNECTED) {
            ServiceEnabler.enable(this, port)
        } else {
            Toast.makeText(this, R.string.toast_turn_on_service, Toast.LENGTH_LONG).show()
            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        return ServiceEnabler.isEnabled(this)
    }

    private fun launcherEntries() = packageManager.queryIntentActivities(
        Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER),
        PackageManager.ResolveInfoFlags.of(0),
    ).filter { it.activityInfo.packageName != packageName }.distinctBy { it.activityInfo.packageName }

    private fun installedApps(): List<InstalledApp> = launcherEntries().map {
        InstalledApp(it.activityInfo.packageName, it.loadLabel(packageManager).toString(), 
            it.activityInfo.applicationInfo.category == ApplicationInfo.CATEGORY_GAME || it.activityInfo.packageName in store.profiles.value)
    }.sortedBy { it.label.lowercase() }

    private fun findLaunchableGames(): List<GameChoice> {
        val known = store.profiles.value.keys
        return launcherEntries()
            .map { GameChoice(it.activityInfo.packageName, it.loadLabel(packageManager).toString()) }
            .filter { it.packageName !in known }
            .sortedBy { it.label.lowercase() }
    }

    /** Brings the game to the front; the editor opens over it as soon as it has the focus. */
    private fun openEditorOver(profile: Profile) {
        if (port.state.value != HelperState.CONNECTED) return showToast(R.string.bar_needs_helper)
        setMaster(true)
        store.saveProfile(profile)
        barStore.update { it.withGame(profile.packageName) }
        val running = KeyMapperService.instance
        if (running != null) running.requestEditor(profile.packageName) else KeyMapperService.requestEditorOnStart(profile.packageName)
        val launch = packageManager.getLaunchIntentForPackage(profile.packageName)
        if (launch == null) return showToast(R.string.toast_cannot_open_game)
        startActivity(launch)
    }

    private fun writeExport(uri: Uri) {
        val text = exportPackage?.let(store::exportProfile) ?: return
        val isWritten = runCatching { contentResolver.openOutputStream(uri)?.use { it.write(text.toByteArray()) } }.isSuccess
        showToast(if (isWritten) R.string.toast_exported else R.string.toast_export_failed)
    }

    private fun readImport(uri: Uri) {
        val text = runCatching { contentResolver.openInputStream(uri)?.use { it.readBytes().decodeToString() } }.getOrNull()
        val profile = text?.let(store::importProfile)
        if (profile != null) barStore.update { it.withGame(profile.packageName) }
        showToast(if (profile != null) R.string.toast_imported else R.string.toast_import_failed)
    }

    private fun showToast(message: Int) = Toast.makeText(this, message, Toast.LENGTH_SHORT).show()

    private companion object {
        const val KEY_EXPLAINED = "explained"
    }
}
