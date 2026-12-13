package org.lineageos.pcwayland

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import org.dessert86.ui.M3
import org.dessert86.ui.M3Theme
import org.lineageos.pcwayland.core.AppShortcut
import org.lineageos.pcwayland.core.LinuxPackage
import org.lineageos.pcwayland.core.LinuxPackages

/**
 * "App info" of a Linux app (README, "Uninstalling"): Launcher3 opens this instead of PcWayland's own Android
 * app info. Shows the container, the desktop entry and the package with its version (asked from the
 * container's package manager), and opens or uninstalls the app. Project Dessert x86: the Updater's Material 3 look.
 */
class LinuxAppInfoActivity : Activity() {
    private lateinit var entry: AppShortcut
    private lateinit var details: LinearLayout

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        entry = intent.getStringExtra(LaunchActivity.EXTRA_SHORTCUT)?.let(AppCatalog(this)::find) ?: return finish()
        title = entry.label
        M3Theme.applyWindowTheme(this)
        val appBar = M3.topAppBar(this, getString(R.string.app_info_title), R.drawable.ic_arrow_back, getString(R.string.back), { finish() })
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, M3.dp(context, 8), 0, M3.dp(context, 24))
        }
        content.addView(header())
        val canUninstall = LinuxPackages.canUninstall(entry.app)
        val actions = M3.buttonRow(this)
        actions.addView(M3.filledButton(this, getString(R.string.app_info_open)) {
            LaunchActivity.launch(applicationContext, entry.id)
            finish()
        })
        if (canUninstall) {
            actions.addView(M3.dangerButton(this, getString(R.string.app_info_uninstall)) {
                startActivity(UninstallActivity.intentFor(this, entry.id))
                finish()
            })
        }
        content.addView(actions, gapped(16))
        val card = M3.card(this, 24)
        card.addView(M3.eyebrow(this, getString(R.string.app_info_details)))
        details = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        card.addView(details)
        content.addView(card, gapped(16))
        setContentView(M3.screen(this, appBar, content, 840))
        showDetails(null, isLoading = canUninstall)
        if (canUninstall) loadPackage()
    }

    private fun gapped(topDp: Int) = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        .apply { topMargin = M3.dp(this@LinuxAppInfoActivity, topDp) }

    /** The app's icon, its name and its container. */
    private fun header(): View {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        row.addView(ImageView(this).apply {
            setImageIcon(AppCatalog(context).iconFor(entry))
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LinearLayout.LayoutParams(M3.dp(this, 72), M3.dp(this, 72)))
        val text = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        text.addView(M3.headline(this, entry.label).apply { isAccessibilityHeading = true })
        text.addView(M3.badge(this, entry.app.container, M3.BADGE_PRIMARY), LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
        ).apply { topMargin = M3.dp(this@LinuxAppInfoActivity, 8) })
        row.addView(text, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
            marginStart = M3.dp(this@LinuxAppInfoActivity, 20)
        })
        return row
    }

    private fun loadPackage() {
        Thread {
            val pkg = Uninstaller.findPackage(entry)
            runOnUiThread { if (!isDestroyed) showDetails(pkg, isLoading = false) }
        }.start()
    }

    /** One line per fact: its label small and muted, its value below it (selectable, for the command). */
    private fun showDetails(pkg: LinuxPackage?, isLoading: Boolean) {
        val app = entry.app
        val packageText = when {
            isLoading -> getString(R.string.app_info_loading)
            pkg == null -> getString(R.string.app_info_no_package)
            else -> pkg.name
        }
        val rows = listOfNotNull(
            getString(R.string.app_info_container) to app.container,
            getString(R.string.app_info_package) to packageText,
            pkg?.version?.takeIf { it.isNotEmpty() }?.let { getString(R.string.app_info_version) to it },
            getString(R.string.app_info_entry) to app.file.ifEmpty { app.id },
            getString(R.string.app_info_command) to app.argv.joinToString(" "),
        )
        details.removeAllViews()
        rows.forEachIndexed { i, (label, value) ->
            if (i > 0) details.addView(M3.divider(this))
            val item = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(0, M3.dp(context, 12), 0, M3.dp(context, 12))
            }
            item.addView(M3.bodySmall(this, label))
            item.addView(M3.bodyLarge(this, value).apply { setTextIsSelectable(true) })
            details.addView(item)
        }
    }
}
