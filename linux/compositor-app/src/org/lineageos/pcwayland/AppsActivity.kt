package org.lineageos.pcwayland

import android.app.Activity
import android.graphics.drawable.RippleDrawable
import android.os.Bundle
import android.content.res.ColorStateList
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import org.dessert86.ui.M3
import org.dessert86.ui.M3Theme
import org.lineageos.pcwayland.core.AppShortcut

/**
 * The "Dessert Linux apps" launcher entry: every graphical app of every container as a grid of tiles (Project Dessert x86: the Updater's
 * Material 3 look, org.dessert86.ui), also reachable as the entry's shortcuts (long press or right click in the launcher).
 */
class AppsActivity : Activity() {
    private lateinit var count: TextView
    private lateinit var grid: LinearLayout
    private var shortcuts: List<AppShortcut> = emptyList()
    private var emptyText = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        CompositorService.start(this) // in the foreground: allowed even when WaylandApp's own start was refused (Project Dessert x86)
        M3Theme.applyWindowTheme(this)
        val refresh = M3.iconButton(this, R.drawable.ic_refresh, getString(R.string.apps_refresh)) { refresh() }
        val appBar = M3.topAppBar(this, getString(R.string.app_name), 0, null, null, refresh)
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, M3.dp(context, 8), 0, M3.dp(context, 24))
        }
        // The Project Dessert banner, as in the Updater (same crop and sizes)
        val wide = M3.wide(this)
        content.addView(M3.banner(this, R.drawable.dessert_linux_apps_header, if (wide) 3.8f else 2.3f, 20, if (wide) 220 else 170),
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = M3.dp(this@AppsActivity, 16) })
        content.addView(M3.headline(this, getString(R.string.apps_heading)).apply { isAccessibilityHeading = true })
        count = M3.bodySmall(this, "").apply { setPadding(0, M3.dp(context, 4), 0, M3.dp(context, 16)) }
        content.addView(count)
        grid = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        content.addView(grid)
        emptyText = R.string.apps_empty
        setContentView(M3.screen(this, appBar, content, if (M3.wide(this)) 1040 else 840))
    }

    override fun onResume() {
        super.onResume()
        show()
        refresh()
    }

    private fun show() {
        shortcuts = AppCatalog(this).shortcuts()
        count.text = resources.getQuantityString(R.plurals.apps_count, shortcuts.size, shortcuts.size)
        count.visibility = if (shortcuts.isEmpty()) View.GONE else View.VISIBLE
        grid.removeAllViews()
        if (shortcuts.isEmpty()) {
            grid.addView(M3.card(this, 24).apply { addView(M3.body(context, getString(emptyText)).apply { setTextColor(M3Theme.onSurfaceVariant(context)) }) })
            return
        }
        val columns = when {
            M3.wide(this) -> 3
            M3.medium(this) -> 2
            else -> 1
        }
        val gap = M3.dp(this, 12)
        shortcuts.chunked(columns).forEachIndexed { rowIndex, rowItems ->
            val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            for (i in 0 until columns) {
                val lp = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f)
                if (i > 0) lp.marginStart = gap
                row.addView(rowItems.getOrNull(i)?.let(::tile) ?: View(this), lp)
            }
            val rlp = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            if (rowIndex > 0) rlp.topMargin = gap
            grid.addView(row, rlp)
        }
    }

    /** One app: its icon, its name and its container as a badge, on a card that opens it. */
    private fun tile(shortcut: AppShortcut): View {
        val card = M3.card(this, 16)
        card.orientation = LinearLayout.HORIZONTAL
        card.gravity = Gravity.CENTER_VERTICAL
        card.layoutTransition = null
        card.background = RippleDrawable(
            ColorStateList.valueOf(M3.alpha(M3Theme.onSurface(this), 0.12f)), card.background, null,
        )
        card.isClickable = true
        card.isFocusable = true
        card.contentDescription = shortcut.label
        card.setOnClickListener { LaunchActivity.launch(applicationContext, shortcut.id) }
        card.setOnLongClickListener {
            startActivity(android.content.Intent(this, LinuxAppInfoActivity::class.java).putExtra(LaunchActivity.EXTRA_SHORTCUT, shortcut.id))
            true
        }
        val icon = ImageView(this).apply {
            setImageIcon(AppCatalog(context).iconFor(shortcut))
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        card.addView(icon, LinearLayout.LayoutParams(M3.dp(this, 48), M3.dp(this, 48)))
        val text = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        text.addView(M3.titleMedium(this, shortcut.label).apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
        })
        val badge = M3.badge(this, shortcut.app.container, M3.BADGE_NEUTRAL)
        text.addView(badge, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
            topMargin = M3.dp(this@AppsActivity, 6)
        })
        card.addView(text, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = M3.dp(this@AppsActivity, 16) })
        return card
    }

    private fun refresh() {
        Thread {
            val isReached = ShortcutSync(applicationContext).run()
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                emptyText = if (isReached) R.string.apps_empty else R.string.daemon_unreachable
                show()
            }
        }.start()
    }
}
