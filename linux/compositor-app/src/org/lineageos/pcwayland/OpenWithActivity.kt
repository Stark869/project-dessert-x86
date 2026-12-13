package org.lineageos.pcwayland

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import org.dessert86.ui.M3
import org.dessert86.ui.M3Theme
import android.widget.Toast
import org.lineageos.pcwayland.core.AppShortcut
import org.lineageos.pcwayland.core.OpenWith

/**
 * "Open with" a Linux app (README, "Open with Linux apps"). Android's chooser lists it through the
 * OpenWith<Type> aliases, one per major type, which ShortcutSync turns on while some Linux app opens that
 * type; Files names the Linux app itself (EXTRA_SHORTCUT, from LinuxAppsProvider). With several apps for
 * the type, a list asks which one. The file reaches the app's Exec field codes as a path of its container.
 */
class OpenWithActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uri = intent.data ?: return finish()
        if (!isAllowed(uri)) return finishWith(R.string.open_with_denied)
        val catalog = AppCatalog(this)
        val type = intent.type ?: runCatching { contentResolver.getType(uri) }.getOrNull() ?: DEFAULT_TYPE
        val chosen = intent.getStringExtra(LaunchActivity.EXTRA_SHORTCUT)?.let(catalog::find)
        val handlers = chosen?.let(::listOf) ?: catalog.handlersOf(type)
        if (handlers.isEmpty()) return finishWith(R.string.open_with_none)
        if (handlers.size == 1) return open(handlers.single(), uri)
        choose(catalog, handlers, uri)
    }

    /** Project Dessert x86: an MD3 dialog (the Updater's surfaces and corners) listing the apps with their icons and containers. */
    private fun choose(catalog: AppCatalog, handlers: List<AppShortcut>, uri: Uri) {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            val p = M3.dp(context, 24)
            setPadding(0, p, 0, M3.dp(context, 12))
            background = M3.roundRect(M3Theme.surfaceContainerHigh(context), M3.dp(context, 28).toFloat())
        }
        root.addView(M3.headline(this, getString(R.string.open_with_title)).apply {
            setPadding(M3.dp(context, 24), 0, M3.dp(context, 24), M3.dp(context, 16))
            isAccessibilityHeading = true
        })
        val dialog = AlertDialog.Builder(this).setView(root).create()
        val list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        handlers.forEach { entry ->
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = M3.dp(context, 64)
                setPadding(M3.dp(context, 24), M3.dp(context, 8), M3.dp(context, 24), M3.dp(context, 8))
                background = RippleDrawable(ColorStateList.valueOf(M3.alpha(M3Theme.onSurface(context), 0.12f)), null,
                    ColorDrawable(Color.WHITE))
                isClickable = true
                setOnClickListener {
                    dialog.setOnDismissListener(null)
                    dialog.dismiss()
                    open(entry, uri)
                }
            }
            row.addView(ImageView(this).apply {
                setImageIcon(catalog.iconFor(entry))
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, LinearLayout.LayoutParams(M3.dp(this, 40), M3.dp(this, 40)))
            val text = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
            text.addView(M3.bodyLarge(this, entry.label))
            text.addView(M3.bodySmall(this, entry.app.container))
            row.addView(text, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = M3.dp(this@OpenWithActivity, 16) })
            list.addView(row)
        }
        root.addView(ScrollView(this).apply { addView(list) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        val actions = LinearLayout(this).apply {
            gravity = Gravity.END
            setPadding(M3.dp(context, 24), M3.dp(context, 8), M3.dp(context, 24), 0)
        }
        actions.addView(M3.textButton(this, getString(android.R.string.cancel)) { dialog.dismiss() })
        root.addView(actions)
        dialog.setOnDismissListener { finish() }
        dialog.show()
        dialog.window?.let {
            it.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            val w = resources.configuration.screenWidthDp.minus(48).coerceIn(280, 560)
            it.setLayout(M3.dp(this, w), ViewGroup.LayoutParams.WRAP_CONTENT)
        }
    }

    // The sender must be able to read the file itself: this app (the system uid) reads any provider, and a
    // copy lands in the shared storage, where other apps could read it.
    private fun isAllowed(uri: Uri): Boolean = when (uri.scheme) {
        "content" -> runCatching {
            initialCaller.checkContentUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED
        }.getOrDefault(false)
        "file" -> true // only taken when already in the shared storage (FileBridge)
        else -> false
    }

    private fun open(entry: AppShortcut, uri: Uri) {
        val context = applicationContext
        finish()
        Thread {
            val home = OpenWith.homeOf(entry.app.user.ifEmpty { DEFAULT_USER })
            val path = FileBridge(context).containerPathOf(uri, home)
                ?: return@Thread toast(context, R.string.open_with_unreadable)
            LaunchActivity.launch(context, entry.id, null, listOf(path))
        }.start()
    }

    private fun finishWith(message: Int) {
        toast(applicationContext, message)
        finish()
    }

    companion object {
        private const val DEFAULT_TYPE = "application/octet-stream"

        /** The container's account when `list` did not name it (pc-containerd's default). */
        private const val DEFAULT_USER = "user"

        /** The alias of a major type (text -> OpenWithText) in the manifest. */
        fun aliasOf(major: String) = "org.lineageos.pcwayland.OpenWith" + major.replaceFirstChar { it.uppercase() }

        private fun toast(context: Context, message: Int) {
            context.mainExecutor.execute { Toast.makeText(context, message, Toast.LENGTH_LONG).show() }
        }
    }
}
