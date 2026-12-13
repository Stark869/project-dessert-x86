package org.lineageos.pcwayland

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import org.dessert86.ui.M3
import android.widget.Toast
import org.lineageos.pcwayland.core.AppShortcut
import org.lineageos.pcwayland.core.LinuxPackage
import org.lineageos.pcwayland.core.LinuxPackages

/**
 * "Uninstall" of a Linux app from Launcher3's menu or App info (README, "Uninstalling"): finds the package,
 * asks for a confirmation naming it, then [Uninstaller] removes it with a notification.
 */
class UninstallActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val entry = intent.getStringExtra(LaunchActivity.EXTRA_SHORTCUT)?.let(AppCatalog(this)::find) ?: return finish()
        if (!LinuxPackages.canUninstall(entry.app)) return finishWith(getString(R.string.uninstall_no_package, entry.label))
        Thread {
            val pkg = Uninstaller.findPackage(entry)
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                if (pkg == null) return@runOnUiThread finishWith(getString(R.string.uninstall_no_package, entry.label))
                confirm(entry, pkg)
            }
        }.start()
    }

    private fun confirm(entry: AppShortcut, pkg: LinuxPackage) {
        // Project Dessert x86: the Updater's MD3 dialog; Cancel, Back or a tap outside close it and this activity.
        M3.dialog(
            this, R.drawable.ic_warning, getString(R.string.uninstall_title, entry.label),
            getString(R.string.uninstall_message, pkg.name, entry.app.container),
            getString(R.string.uninstall_confirm), { Uninstaller.start(this, entry, pkg) }, getString(R.string.uninstall_cancel),
        ).setOnDismissListener { finish() }
    }

    private fun finishWith(message: String) {
        Toast.makeText(applicationContext, message, Toast.LENGTH_LONG).show()
        finish()
    }

    companion object {
        fun intentFor(context: Context, shortcutId: String): Intent =
            Intent(context, UninstallActivity::class.java).putExtra(LaunchActivity.EXTRA_SHORTCUT, shortcutId)
    }
}
