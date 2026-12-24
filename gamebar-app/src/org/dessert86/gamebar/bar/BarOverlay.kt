package org.dessert86.gamebar.bar

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs
import org.dessert86.gamebar.core.BarContent
import org.lineageos.pckeymapper.R

enum class KeysState { HIDDEN, ON, OFF, NO_HELPER }

data class Reading(val label: String, val value: String, val color: Int)

data class BarModel(val content: BarContent, val readings: List<Reading>, val keys: KeysState, val isFolded: Boolean)

/**
 * The bar's window: a pill of plain views over the app in front, in Dessert Toolbox's dark colours. It never takes the keyboard focus;
 * only its own pixels take clicks, and none while the mouse aims.
 */
class BarOverlay(private val context: Context, private val actions: Actions) {
    interface Actions {
        fun onScreenshot()
        fun onKeys()
        fun onEdit()
        fun onFoldToggle()

        /** The bar was dragged; its top-left corner is now at ([x], [y]) on the screen. */
        fun onDragged(x: Int, y: Int)
    }

    private val windows = context.getSystemService(WindowManager::class.java)
    private val density = context.resources.displayMetrics.density
    private var root: LinearLayout? = null
    private var params: WindowManager.LayoutParams? = null
    private var shape: BarModel? = null
    private val values = mutableListOf<TextView>()

    val isShowing: Boolean get() = root != null
    val width: Int get() = root?.measuredWidth ?: 0
    val height: Int get() = root?.measuredHeight ?: 0
    val bounds: Rect? get() = params?.let { Rect(it.x, it.y, it.x + width, it.y + height) }

    /** [place] gets the bar's size and gives its top-left corner on the screen. */
    fun show(model: BarModel, isTouchable: Boolean, place: (Int, Int) -> Pair<Int, Int>) {
        val view = root ?: LinearLayout(context).also { root = it }
        if (shape?.copy(readings = emptyList()) != model.copy(readings = emptyList()) || values.size != model.readings.size) build(view, model)
        model.readings.forEachIndexed { i, reading ->
            values[i].text = "${reading.label} ${reading.value}"
            values[i].setTextColor(reading.color)
            values[i].contentDescription = "${reading.label} ${reading.value}"
        }
        shape = model
        if (!screenshotHidden) view.visibility = View.VISIBLE
        view.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
        val (x, y) = place(view.measuredWidth, view.measuredHeight)
        val next = (params ?: newParams()).apply {
            // While it is dragged the place belongs to the pointer.
            if (!isDragging) {
                this.x = x
                this.y = y
            }
            flags = if (isTouchable) flags and NOT_TOUCHABLE.inv() else flags or NOT_TOUCHABLE
        }
        if (params == null) windows.addView(view, next) else if (!isDragging) windows.updateViewLayout(view, next)
        params = next
    }

    private var screenshotHidden = false

    /** Hidden until the next [show]. */
    fun setHidden(isHidden: Boolean) {
        root?.visibility = if (isHidden) View.INVISIBLE else View.VISIBLE
    }

    /** Hidden for a screenshot: [show] leaves it hidden until this is turned off. */
    fun setHiddenForScreenshot(isHidden: Boolean) {
        screenshotHidden = isHidden
        setHidden(isHidden)
    }

    fun hide() {
        val view = root ?: return
        if (params != null) runCatching { windows.removeViewImmediate(view) }
        root = null
        params = null
        shape = null
        values.clear()
    }

    private fun newParams() = WindowManager.LayoutParams(
        WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.START
        layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        title = "Dessert Game Bar"
    }

    private fun build(view: LinearLayout, model: BarModel) {
        view.removeAllViews()
        values.clear()
        view.orientation = LinearLayout.HORIZONTAL
        view.gravity = Gravity.CENTER_VERTICAL
        view.setPadding(dp(4), dp(4), dp(6), dp(4))
        view.background = GradientDrawable().apply {
            setColor(SURFACE)
            cornerRadius = dp(20).toFloat()
            setStroke(dp(1), OUTLINE)
        }
        view.addView(handle(model.isFolded))
        if (model.isFolded) return
        model.readings.forEach { _ -> view.addView(readingView().also(values::add)) }
        val hasReadings = model.readings.isNotEmpty()
        if (model.content != BarContent.GAME_KEYS) {
            if (hasReadings) view.addView(divider())
            view.addView(button(R.drawable.ic_bar_screenshot, R.string.bar_screenshot) { actions.onScreenshot() })
        }
        if (model.content != BarContent.NORMAL) {
            if (model.keys != KeysState.HIDDEN) view.addView(keysButton(model.keys))
            view.addView(button(R.drawable.ic_bar_edit, R.string.bar_edit) { actions.onEdit() }.apply { dimIf(model.keys == KeysState.NO_HELPER) })
        }
        view.addView(button(R.drawable.ic_bar_fold, R.string.bar_fold) { actions.onFoldToggle() })
    }

    private fun keysButton(state: KeysState) = button(R.drawable.ic_bar_keys, if (state == KeysState.ON) R.string.bar_keys_on else R.string.bar_keys_off) {
        actions.onKeys()
    }.apply {
        if (state == KeysState.ON) {
            imageTintList = ColorStateList.valueOf(ON_PRIMARY_CONTAINER)
            background = RippleDrawable(ColorStateList.valueOf(RIPPLE), pill(PRIMARY_CONTAINER), null)
        }
        dimIf(state != KeysState.ON)
    }

    private fun View.dimIf(isDim: Boolean) {
        alpha = if (isDim) 0.45f else 1f
    }

    private var isDragging = false

    private fun handle(isFolded: Boolean) = ImageView(context).apply {
        setImageResource(R.drawable.ic_bar_handle)
        imageTintList = ColorStateList.valueOf(ON_SURFACE_VARIANT)
        contentDescription = context.getString(if (isFolded) R.string.bar_unfold else R.string.bar_move)
        tooltipText = contentDescription
        setPadding(dp(2), dp(6), dp(2), dp(6))
        layoutParams = LinearLayout.LayoutParams(dp(24), dp(32))
        val slop = ViewConfiguration.get(context).scaledTouchSlop
        var startX = 0f
        var startY = 0f
        var fromX = 0
        var fromY = 0
        setOnTouchListener { _, event ->
            val p = params ?: return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startX = event.rawX; startY = event.rawY; fromX = p.x; fromY = p.y; isDragging = false
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!isDragging && (abs(event.rawX - startX) > slop || abs(event.rawY - startY) > slop)) isDragging = true
                    if (isDragging) {
                        p.x = fromX + (event.rawX - startX).toInt()
                        p.y = fromY + (event.rawY - startY).toInt()
                        root?.let { windows.updateViewLayout(it, p) }
                    }
                }
                MotionEvent.ACTION_UP -> {
                    if (isDragging) {
                        isDragging = false
                        actions.onDragged(p.x, p.y)
                    } else if (isFolded) {
                        actions.onFoldToggle()
                    }
                }
                MotionEvent.ACTION_CANCEL -> isDragging = false
            }
            true
        }
    }

    private fun readingView() = TextView(context).apply {
        textSize = 13f
        setSingleLine(true)
        setPadding(dp(6), 0, dp(6), 0)
        includeFontPadding = false
        gravity = Gravity.CENTER_VERTICAL
    }

    private fun divider() = View(context).apply {
        setBackgroundColor(OUTLINE)
        layoutParams = LinearLayout.LayoutParams(dp(1), dp(20)).apply { setMargins(dp(4), 0, dp(4), 0) }
    }

    private fun button(icon: Int, label: Int, onClick: () -> Unit) = ImageView(context).apply {
        setImageResource(icon)
        imageTintList = ColorStateList.valueOf(ON_SURFACE)
        contentDescription = context.getString(label)
        tooltipText = contentDescription
        setPadding(dp(6), dp(6), dp(6), dp(6))
        background = RippleDrawable(ColorStateList.valueOf(RIPPLE), null, pill(0xFFFFFFFF.toInt()))
        layoutParams = LinearLayout.LayoutParams(dp(32), dp(32)).apply { setMargins(dp(1), 0, dp(1), 0) }
        setOnClickListener { onClick() }
    }

    private fun pill(color: Int) = GradientDrawable().apply { setColor(color); cornerRadius = dp(16).toFloat() }

    private fun dp(value: Int) = (value * density).toInt()

    companion object {
        private const val NOT_TOUCHABLE = WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE

        // Dessert Toolbox's dark scheme (updater-app ui/M3Theme): surface container, outline variant, on surface, primary container.
        const val SURFACE = 0xEB1B2120.toInt()
        const val OUTLINE = 0xFF3F4946.toInt()
        const val ON_SURFACE = 0xFFDEE4E1.toInt()
        const val ON_SURFACE_VARIANT = 0xFFBFC9C5.toInt()
        const val PRIMARY_CONTAINER = 0xFF254F42.toInt()
        const val ON_PRIMARY_CONTAINER = 0xFFBFECD9.toInt()
        const val RIPPLE = 0x33DEE4E1
        const val WARM = 0xFFFFCA75.toInt()
        const val HOT = 0xFFFF9A92.toInt()
    }
}
