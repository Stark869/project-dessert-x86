// Project Dessert x86: a copy of updater-app/src/org/dessert86/updater/ui/M3.java (the Updater's look) with only the package and R changed.
// Edit the Updater's file and re-copy: tools/test_m3_copy.sh fails when they differ.
package org.dessert86.ui;

import android.animation.LayoutTransition;
import android.animation.ValueAnimator;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.InsetDrawable;
import android.graphics.drawable.LayerDrawable;
import android.graphics.drawable.RippleDrawable;
import android.graphics.drawable.StateListDrawable;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.ImageSpan;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.animation.PathInterpolator;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.Spinner;
import android.widget.Switch;
import android.widget.TextView;

import org.lineageos.pcwayland.R;

/**
 * Material Design 3 components for plain Android Views (the app has no libraries): screen scaffold with a top app bar and
 * edge-to-edge insets, buttons (40dp visible, 48dp touch target, focus ring), icon buttons, switch list items, outlined text
 * fields, status chips, primary tabs, dialogs, the type scale and layout motion. Colors come from M3Theme.
 * Spacing follows the 4/8dp grid.
 */
public final class M3 {
    public static final int BADGE_NEUTRAL = 0;
    public static final int BADGE_SUCCESS = 1;
    public static final int BADGE_WARNING = 2;
    public static final int BADGE_ERROR = 3;
    public static final int BADGE_PRIMARY = 4;

    /** Larger than any view: GradientDrawable clamps it to half the height, which gives the "full" (pill) shape. */
    private static final float FULL = 10000f;

    /** MD3 easing (motion tokens). */
    public static final PathInterpolator EMPHASIZED = new PathInterpolator(0.2f, 0f, 0f, 1f);
    public static final PathInterpolator EMPHASIZED_DECELERATE = new PathInterpolator(0.05f, 0.7f, 0.1f, 1f);
    public static final PathInterpolator EMPHASIZED_ACCELERATE = new PathInterpolator(0.3f, 0f, 0.8f, 0.15f);

    private M3() {}

    public static int dp(Context c, int v) {
        return (int) (v * c.getResources().getDisplayMetrics().density + 0.5f);
    }

    private static int sp(Context c, float v) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, v, c.getResources().getDisplayMetrics()));
    }

    /** color at alpha 0-1 (state layers, disabled colors). */
    public static int alpha(int color, float a) {
        return (color & 0x00FFFFFF) | (Math.round(a * 255) << 24);
    }

    public static GradientDrawable roundRect(int bgColor, float radiusPx) {
        GradientDrawable d = new GradientDrawable();
        d.setShape(GradientDrawable.RECTANGLE);
        d.setColor(bgColor);
        d.setCornerRadius(radiusPx);
        return d;
    }

    public static GradientDrawable roundRectBorder(int bgColor, int borderColor, int borderWidthPx, float radiusPx) {
        GradientDrawable d = roundRect(bgColor, radiusPx);
        d.setStroke(borderWidthPx, borderColor);
        return d;
    }

    public static RippleDrawable ripple(Drawable content, int rippleColor, float radiusPx) {
        GradientDrawable mask = roundRect(Color.WHITE, radiusPx);
        return new RippleDrawable(ColorStateList.valueOf(rippleColor), content, mask);
    }

    /** The MD3 focus indicator: a 3dp secondary ring, shown only for keyboard focus (buttons are not focusable in touch mode). */
    private static Drawable focusRing(Context c, float radiusPx) {
        StateListDrawable s = new StateListDrawable();
        s.addState(new int[] {android.R.attr.state_focused}, roundRectBorder(Color.TRANSPARENT, M3Theme.secondary(c), dp(c, 3), radiusPx));
        s.addState(new int[] {}, new ColorDrawable(Color.TRANSPARENT));
        return s;
    }

    /** A drawable resource tinted with color, sizeDp square. */
    public static Drawable icon(Context c, int res, int color, int sizeDp) {
        Drawable d = c.getDrawable(res).mutate();
        d.setTint(color);
        int s = dp(c, sizeDp);
        d.setBounds(0, 0, s, s);
        return d;
    }

    // -------------------------------------------------------------------------------- Responsive layout & screen scaffold
    public static boolean medium(Context c) {
        return c.getResources().getConfiguration().screenWidthDp >= 600;
    }

    /** True when the window is wide enough (tablet landscape / laptop) for two columns of cards. */
    public static boolean wide(Context c) {
        return c.getResources().getConfiguration().screenWidthDp >= 840;
    }

    /** MD3 window margin: 16dp compact, 24dp medium and wider. */
    public static int marginDp(Context c) {
        return medium(c) ? 24 : 16;
    }

    /** Width the content gets inside responsiveScaffold: the window minus both margins, at most maxWidthDp. */
    public static int contentWidthDp(Context c, int maxWidthDp) {
        int avail = Math.max(280, c.getResources().getConfiguration().screenWidthDp - 2 * marginDp(c));
        return maxWidthDp > 0 ? Math.min(maxWidthDp, avail) : avail;
    }

    public static View responsiveScaffold(Context c, View innerContent, int maxWidthDp) {
        FrameLayout outer = new FrameLayout(c);
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(
                maxWidthDp > 0 ? dp(c, contentWidthDp(c, maxWidthDp)) : FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER_HORIZONTAL
        );
        int horiz = dp(c, marginDp(c));
        lp.setMargins(horiz, 0, horiz, 0);
        outer.addView(innerContent, lp);
        return outer;
    }

    /**
     * The whole screen: a fixed top app bar over scrolling content (centered, at most maxWidthDp), drawn edge to edge. The system
     * bars' insets pad it (the status bar area takes the app bar's color; the content scrolls behind the navigation bar / taskbar
     * and ends above it, or above the keyboard). The app bar turns surfaceContainer once the content is scrolled (MD3 "on scroll").
     * Call M3Theme.applyWindowTheme first, then setContentView with the result.
     */
    public static View screen(Activity a, View appBar, View content, int maxWidthDp) {
        final LinearLayout outer = new LinearLayout(a);
        outer.setOrientation(LinearLayout.VERTICAL);
        final int flat = M3Theme.surface(a), raised = M3Theme.surfaceContainer(a);
        outer.setBackgroundColor(flat);
        appBar.setBackgroundColor(flat);
        outer.addView(appBar, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        final ScrollView scroll = new ScrollView(a);
        scroll.setFillViewport(true);
        scroll.setClipToPadding(false);
        scroll.addView(responsiveScaffold(a, content, maxWidthDp));
        outer.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        final boolean[] lifted = {false};
        scroll.setOnScrollChangeListener((v, x, y, ox, oy) -> {
            boolean up = y > 0;
            if (up == lifted[0]) return;
            lifted[0] = up;
            ValueAnimator an = ValueAnimator.ofArgb(up ? flat : raised, up ? raised : flat);
            an.setDuration(300);
            an.setInterpolator(EMPHASIZED);
            an.addUpdateListener(va -> {
                int col = (int) va.getAnimatedValue();
                appBar.setBackgroundColor(col);
                outer.setBackgroundColor(col);
            });
            an.start();
        });

        outer.setOnApplyWindowInsetsListener((v, insets) -> {
            Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            Insets ime = insets.getInsets(WindowInsets.Type.ime());
            v.setPadding(bars.left, bars.top, bars.right, 0);
            scroll.setPadding(0, 0, 0, Math.max(bars.bottom, ime.bottom));
            return WindowInsets.CONSUMED;
        });
        return outer;
    }

    /**
     * MD3 small top app bar: 64dp, optional navigation icon (e.g. back), title (titleLarge), trailing action icon buttons.
     * navIcon 0 = none.
     */
    public static LinearLayout topAppBar(Context c, String title, int navIcon, String navDesc, View.OnClickListener onNav, View... actions) {
        LinearLayout bar = new LinearLayout(c);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setMinimumHeight(dp(c, 64));
        int edge = dp(c, marginDp(c) - 12);   // a 48dp icon button holds a 24dp icon 12dp in: the icon lines up with the margin
        bar.setPadding(navIcon != 0 ? edge : dp(c, marginDp(c)), 0, edge, 0);
        if (navIcon != 0) {
            bar.addView(iconButton(c, navIcon, navDesc, onNav));
        }
        TextView t = titleLarge(c, title);
        t.setSingleLine(true);
        t.setEllipsize(android.text.TextUtils.TruncateAt.END);
        t.setAccessibilityHeading(true);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        if (navIcon != 0) tlp.setMarginStart(dp(c, 4));
        bar.addView(t, tlp);
        for (View v : actions) bar.addView(v);
        return bar;
    }

    /** MD3 standard icon button: a 24dp icon in a 48dp round touch target, with tooltip and content description. */
    public static ImageButton iconButton(Context c, int iconRes, String description, View.OnClickListener l) {
        ImageButton b = new ImageButton(c);
        b.setImageDrawable(icon(c, iconRes, M3Theme.onSurfaceVariant(c), 24));
        b.setScaleType(ImageView.ScaleType.CENTER);
        float r = FULL;
        GradientDrawable mask = roundRect(Color.WHITE, r);
        mask.setShape(GradientDrawable.OVAL);
        RippleDrawable rp = new RippleDrawable(ColorStateList.valueOf(alpha(M3Theme.onSurfaceVariant(c), 0.12f)), null, mask);
        StateListDrawable ring = new StateListDrawable();
        GradientDrawable ringShape = new GradientDrawable();
        ringShape.setShape(GradientDrawable.OVAL);
        ringShape.setStroke(dp(c, 3), M3Theme.secondary(c));
        ring.addState(new int[] {android.R.attr.state_focused}, ringShape);
        ring.addState(new int[] {}, new ColorDrawable(Color.TRANSPARENT));
        b.setBackground(new LayerDrawable(new Drawable[] {rp, ring}));
        b.setContentDescription(description);
        b.setTooltipText(description);
        b.setOnClickListener(l);
        b.setLayoutParams(new LinearLayout.LayoutParams(dp(c, 48), dp(c, 48)));
        b.setMinimumWidth(dp(c, 48));
        b.setMinimumHeight(dp(c, 48));
        return b;
    }

    // -------------------------------------------------------------------------------- Cards & banner
    public static LinearLayout card(Context c, int padDp) {
        LinearLayout l = new LinearLayout(c);
        l.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(c, padDp);
        l.setPadding(pad, pad, pad, pad);
        float r = dp(c, 20);
        int bg = M3Theme.surfaceContainer(c);
        int border = M3Theme.outlineVariant(c);
        l.setBackground(roundRectBorder(bg, border, dp(c, 1), r));
        animateLayout(l);
        return l;
    }

    public static LinearLayout card(Context c) {
        return card(c, 16);
    }

    /**
     * A banner picture with rounded corners, drawn at width / aspect height (capped at maxHeightDp)
     * and cropped to the middle.
     */
    public static ImageView banner(Context c, int drawableRes, float aspect, int radiusDp, int maxHeightDp) {
        return banner(c, drawableRes, aspect, radiusDp, maxHeightDp, 0.5f);
    }

    /**
     * As above, but the crop keeps the picture's row at focusY (0 = top, 1 = bottom) in the middle of the banner when
     * it can, so text that sits off-centre in the picture is not cut.
     */
    public static ImageView banner(Context c, int drawableRes, float aspect, int radiusDp, int maxHeightDp, float focusY) {
        ImageView v = new ImageView(c) {
            @Override
            protected void onMeasure(int w, int h) {
                int width = View.MeasureSpec.getSize(w);
                int desiredH = Math.round(width / aspect);
                if (maxHeightDp > 0) desiredH = Math.min(desiredH, dp(c, maxHeightDp));
                setMeasuredDimension(width, desiredH);
            }

            @Override
            protected void onSizeChanged(int w, int h, int oldw, int oldh) {
                super.onSizeChanged(w, h, oldw, oldh);
                android.graphics.drawable.Drawable d = getDrawable();
                if (d == null || w == 0 || h == 0) return;
                int dw = d.getIntrinsicWidth(), dh = d.getIntrinsicHeight();
                if (dw <= 0 || dh <= 0) return;
                float scale = Math.max((float) w / dw, (float) h / dh);
                float dx = (w - dw * scale) / 2f;
                float dy = h / 2f - focusY * dh * scale;
                dy = Math.max(h - dh * scale, Math.min(0f, dy));
                android.graphics.Matrix m = new android.graphics.Matrix();
                m.setScale(scale, scale);
                m.postTranslate(Math.round(dx), Math.round(dy));
                setImageMatrix(m);
            }
        };
        v.setImageResource(drawableRes);
        v.setScaleType(ImageView.ScaleType.MATRIX);
        v.setBackground(roundRectBorder(M3Theme.surfaceContainerLow(c), M3Theme.outlineVariant(c), dp(c, 1), dp(c, radiusDp)));
        v.setClipToOutline(true);
        v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        return v;
    }

    /**
     * The whole banner picture, never cropped, across the full width of the column: its height follows the picture's aspect
     * ratio up to maxHeightDp; past that the picture is centred and the sides are filled with fill, the picture's own
     * background colour, so the banner keeps the cards' width without cutting anything off.
     */
    public static ImageView bannerWhole(Context c, int drawableRes, int fill, int radiusDp, int maxHeightDp) {
        ImageView v = new ImageView(c) {
            @Override
            protected void onMeasure(int w, int h) {
                int width = View.MeasureSpec.getSize(w);
                android.graphics.drawable.Drawable d = getDrawable();
                int dw = d == null ? 0 : d.getIntrinsicWidth(), dh = d == null ? 0 : d.getIntrinsicHeight();
                int height = dw > 0 && dh > 0 ? Math.round((float) width * dh / dw) : 0;
                if (maxHeightDp > 0) height = Math.min(height, dp(c, maxHeightDp));
                setMeasuredDimension(width, height);
            }
        };
        v.setImageResource(drawableRes);
        v.setScaleType(ImageView.ScaleType.FIT_CENTER);
        v.setBackground(roundRectBorder(fill, M3Theme.outlineVariant(c), dp(c, 1), dp(c, radiusDp)));
        v.setClipToOutline(true);
        v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        return v;
    }

    // -------------------------------------------------------------------------------- Motion
    /**
     * MD3 motion for views that appear, disappear or change size inside group: enter with emphasized-decelerate (400ms), exit with
     * emphasized-accelerate (200ms), and the others move with emphasized (300ms).
     */
    public static void animateLayout(ViewGroup... groups) {
        for (ViewGroup g : groups) {
            LayoutTransition t = new LayoutTransition();
            t.enableTransitionType(LayoutTransition.CHANGING);
            t.setDuration(LayoutTransition.APPEARING, 400);
            t.setInterpolator(LayoutTransition.APPEARING, EMPHASIZED_DECELERATE);
            t.setDuration(LayoutTransition.DISAPPEARING, 200);
            t.setInterpolator(LayoutTransition.DISAPPEARING, EMPHASIZED_ACCELERATE);
            for (int type : new int[] {LayoutTransition.CHANGE_APPEARING, LayoutTransition.CHANGE_DISAPPEARING, LayoutTransition.CHANGING}) {
                t.setDuration(type, 300);
                t.setInterpolator(type, EMPHASIZED);
                t.setStartDelay(type, 0);
            }
            t.setStartDelay(LayoutTransition.APPEARING, 0);
            t.setStartDelay(LayoutTransition.DISAPPEARING, 0);
            g.setLayoutTransition(t);
        }
    }

    // -------------------------------------------------------------------------------- Buttons & flow row
    private enum Kind { FILLED, TONAL, OUTLINED, TEXT, DANGER }

    /** Enabled or not: the button's own state lists draw MD3's disabled colors (onSurface at 12% / 38%). */
    public static void setButtonEnabled(Button b, boolean enabled) {
        b.setEnabled(enabled);
    }

    /**
     * An MD3 common button: 40dp tall container with the full (pill) shape inside a 48dp touch target, labelLarge text, a state
     * layer in the label's color, a focus ring and disabled colors.
     */
    private static Button button(Context c, String label, View.OnClickListener l, Kind k) {
        int on = M3Theme.onSurface(c), bg, fg, border = 0;
        switch (k) {
            case FILLED: bg = M3Theme.primary(c); fg = M3Theme.onPrimary(c); break;
            case TONAL: bg = M3Theme.secondaryContainer(c); fg = M3Theme.onSecondaryContainer(c); break;
            case DANGER: bg = M3Theme.errorContainer(c); fg = M3Theme.onErrorContainer(c); break;
            case OUTLINED: bg = Color.TRANSPARENT; fg = M3Theme.primary(c); border = M3Theme.outline(c); break;
            default: bg = Color.TRANSPARENT; fg = M3Theme.primary(c); break;
        }
        boolean hasFill = bg != Color.TRANSPARENT;
        StateListDrawable container = new StateListDrawable();
        container.addState(new int[] {-android.R.attr.state_enabled}, border != 0
                ? roundRectBorder(Color.TRANSPARENT, alpha(on, 0.12f), dp(c, 1), FULL)
                : roundRect(hasFill ? alpha(on, 0.12f) : Color.TRANSPARENT, FULL));
        container.addState(new int[] {}, border != 0 ? roundRectBorder(Color.TRANSPARENT, border, dp(c, 1), FULL) : roundRect(bg, FULL));
        int v = dp(c, 4);
        Drawable visible = new InsetDrawable(ripple(container, alpha(fg, 0.12f), FULL), 0, v, 0, v);
        Button b = new Button(c);
        b.setBackground(new LayerDrawable(new Drawable[] {visible, focusRing(c, FULL)}));
        b.setText(label);
        b.setAllCaps(false);
        b.setTextSize(14);
        b.setLetterSpacing(0.1f / 14);
        b.setTypeface(medium());
        b.setTextColor(new ColorStateList(new int[][] {{-android.R.attr.state_enabled}, {}}, new int[] {alpha(on, 0.38f), fg}));
        int h = dp(c, k == Kind.TEXT ? 12 : 24);
        b.setPadding(h, dp(c, 10), h, dp(c, 10));
        b.setGravity(Gravity.CENTER);
        b.setMinWidth(0);
        b.setMinimumWidth(dp(c, 48));
        b.setMinHeight(0);
        b.setMinimumHeight(dp(c, 48));
        b.setStateListAnimator(null);
        b.setOnClickListener(l);
        return b;
    }

    public static Button filledButton(Context c, String label, View.OnClickListener l) {
        return button(c, label, l, Kind.FILLED);
    }

    public static Button tonalButton(Context c, String label, View.OnClickListener l) {
        return button(c, label, l, Kind.TONAL);
    }

    public static Button outlinedButton(Context c, String label, View.OnClickListener l) {
        return button(c, label, l, Kind.OUTLINED);
    }

    public static Button textButton(Context c, String label, View.OnClickListener l) {
        return button(c, label, l, Kind.TEXT);
    }

    public static Button dangerButton(Context c, String label, View.OnClickListener l) {
        return button(c, label, l, Kind.DANGER);
    }

    /**
     * Wrapping horizontal row for buttons so long labels never clip on narrow or split-screen windows. 8dp between buttons; rows
     * touch, since each button's 48dp touch target already leaves 8dp between the visible containers.
     */
    public static ViewGroup buttonRow(Context c) {
        final int gapX = dp(c, 8);
        final int gapY = 0;
        ViewGroup row = new ViewGroup(c) {
            @Override
            protected void onMeasure(int widthSpec, int heightSpec) {
                int maxW = MeasureSpec.getSize(widthSpec);
                int mode = MeasureSpec.getMode(widthSpec);
                int childWSpec = mode == MeasureSpec.UNSPECIFIED
                        ? MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
                        : MeasureSpec.makeMeasureSpec(maxW, MeasureSpec.AT_MOST);
                int childHSpec = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED);

                int x = 0, y = 0, rowH = 0, usedW = 0;
                for (int i = 0; i < getChildCount(); i++) {
                    View ch = getChildAt(i);
                    if (ch.getVisibility() == View.GONE) continue;
                    ch.measure(childWSpec, childHSpec);
                    int cw = ch.getMeasuredWidth();
                    int chH = ch.getMeasuredHeight();
                    if (mode != MeasureSpec.UNSPECIFIED && x > 0 && x + cw > maxW) {
                        y += rowH + gapY;
                        x = 0;
                        rowH = 0;
                    }
                    x += cw + gapX;
                    usedW = Math.max(usedW, x - gapX);
                    rowH = Math.max(rowH, chH);
                }
                int totalH = rowH > 0 ? y + rowH : 0;
                int finalW = mode == MeasureSpec.EXACTLY ? maxW : Math.min(maxW, usedW);
                setMeasuredDimension(finalW, resolveSize(totalH + getPaddingTop() + getPaddingBottom(), heightSpec));
            }

            @Override
            protected void onLayout(boolean changed, int l, int t, int r, int b) {
                int maxW = r - l;
                int x = 0, y = getPaddingTop(), rowH = 0;
                for (int i = 0; i < getChildCount(); i++) {
                    View ch = getChildAt(i);
                    if (ch.getVisibility() == View.GONE) continue;
                    int cw = ch.getMeasuredWidth();
                    int chH = ch.getMeasuredHeight();
                    if (x > 0 && x + cw > maxW) {
                        y += rowH + gapY;
                        x = 0;
                        rowH = 0;
                    }
                    ch.layout(x, y, x + cw, y + chH);
                    x += cw + gapX;
                    rowH = Math.max(rowH, chH);
                }
            }
        };
        animateLayout(row);
        return row;
    }

    // -------------------------------------------------------------------------------- Text fields
    /** MD3 outlined text field: 4dp corners, outline (1dp) or primary (2dp) when focused, bodyLarge text, 56dp tall on one line. */
    public static void styleEditText(Context c, EditText e) {
        e.setTextColor(M3Theme.onSurface(c));
        e.setHintTextColor(M3Theme.onSurfaceVariant(c));
        e.setTextSize(16);
        e.setLineHeight(sp(c, 24));
        e.setPadding(dp(c, 16), dp(c, 16), dp(c, 16), dp(c, 16));
        float r = dp(c, 4);
        StateListDrawable bg = new StateListDrawable();
        bg.addState(new int[] {android.R.attr.state_focused},
                roundRectBorder(Color.TRANSPARENT, M3Theme.primary(c), dp(c, 2), r));
        bg.addState(new int[] {},
                roundRectBorder(Color.TRANSPARENT, M3Theme.outline(c), dp(c, 1), r));
        e.setBackground(bg);
    }

    /** A styled text field with its label above it (the label names the field for TalkBack too). */
    public static LinearLayout textField(Context c, String label, EditText e) {
        styleEditText(c, e);
        if (e.getId() == View.NO_ID) e.setId(View.generateViewId());
        LinearLayout l = new LinearLayout(c);
        l.setOrientation(LinearLayout.VERTICAL);
        TextView t = bodySmall(c, label);
        t.setPadding(dp(c, 4), 0, 0, dp(c, 4));
        t.setLabelFor(e.getId());
        l.addView(t);
        l.addView(e, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        return l;
    }

    public static void styleSpinner(Context c, Spinner sp) {
        float r = dp(c, 4);
        sp.setBackground(roundRectBorder(Color.TRANSPARENT, M3Theme.outline(c), dp(c, 1), r));
        sp.setPadding(dp(c, 16), dp(c, 8), dp(c, 16), dp(c, 8));
    }

    // -------------------------------------------------------------------------------- Switches (list items)
    public interface OnSwitchListener {
        void onChanged(Switch sw, boolean checked);
    }

    public static Switch styledSwitch(Context c, boolean checked) {
        Switch sw = new Switch(c);
        sw.setChecked(checked);
        int[][] states = new int[][] {
                new int[] {-android.R.attr.state_enabled},
                new int[] {android.R.attr.state_checked},
                new int[] {}
        };
        int on = M3Theme.onSurface(c);
        sw.setThumbTintList(new ColorStateList(states, new int[] {
                alpha(on, 0.38f), M3Theme.onPrimary(c), M3Theme.outline(c)
        }));
        sw.setTrackTintList(new ColorStateList(states, new int[] {
                alpha(on, 0.12f), M3Theme.primary(c), M3Theme.surfaceContainerHighest(c)
        }));
        return sw;
    }

    /**
     * MD3 list item with a trailing switch: the whole row is one control (tap, keyboard, TalkBack "switch, on/off"), headline in
     * bodyLarge and supporting text in bodyMedium. The row reaches 8dp past the card's padding on each side so its text lines up
     * with the card's other text while the ripple has room. outSwitch[0] / outHelp[0] (either may be null) receive the switch and
     * the supporting text.
     */
    public static LinearLayout switchTile(Context c, String label, boolean checked, String help,
            final OnSwitchListener listener, final Switch[] outSwitch, final TextView[] outHelp) {
        final LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(c, 8), dp(c, 12), dp(c, 8), dp(c, 12));
        row.setMinimumHeight(dp(c, 56));
        float r = dp(c, 12);
        row.setBackground(new LayerDrawable(new Drawable[] {
                ripple(new ColorDrawable(Color.TRANSPARENT), alpha(M3Theme.onSurface(c), 0.12f), r), focusRing(c, r)}));
        row.setFocusable(true);
        row.setClickable(true);
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rlp.setMargins(-dp(c, 8), 0, -dp(c, 8), 0);
        row.setLayoutParams(rlp);

        LinearLayout textCol = new LinearLayout(c);
        textCol.setOrientation(LinearLayout.VERTICAL);
        textCol.addView(bodyLarge(c, label));
        TextView sub = body(c, help == null ? "" : help);
        sub.setTextColor(M3Theme.onSurfaceVariant(c));
        sub.setVisibility(help == null || help.isEmpty() ? View.GONE : View.VISIBLE);
        textCol.addView(sub);
        if (outHelp != null && outHelp.length > 0) outHelp[0] = sub;
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f);
        tlp.setMarginEnd(dp(c, 16));
        row.addView(textCol, tlp);

        final Switch sw = styledSwitch(c, checked);
        sw.setFocusable(false);
        sw.setClickable(false);
        sw.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        sw.setOnCheckedChangeListener((b, on) -> {
            if (listener != null) listener.onChanged(sw, on);
        });
        row.addView(sw);
        row.setTag(sw);
        row.setOnClickListener(v -> { if (sw.isEnabled()) sw.toggle(); });
        row.setAccessibilityDelegate(new View.AccessibilityDelegate() {
            @Override
            public void onInitializeAccessibilityNodeInfo(View host, AccessibilityNodeInfo info) {
                super.onInitializeAccessibilityNodeInfo(host, info);
                info.setClassName(Switch.class.getName());
                info.setCheckable(true);
                info.setChecked(sw.isChecked());
            }
        });
        if (outSwitch != null && outSwitch.length > 0) outSwitch[0] = sw;
        return row;
    }

    /** Enables or disables a switchTile row and its switch (disabled: 38% opacity, as MD3's disabled list item). */
    public static void setTileEnabled(View row, boolean enabled) {
        row.setEnabled(enabled);
        if (row.getTag() instanceof Switch) ((Switch) row.getTag()).setEnabled(enabled);
        row.setAlpha(enabled ? 1f : 0.38f);
    }

    // -------------------------------------------------------------------------------- Status chips
    /** A small status label (chip shape) whose changes TalkBack announces; success, warning and error carry an icon. */
    public static TextView badge(Context c, String text, int type) {
        TextView t = new TextView(c);
        t.setTextSize(12);
        t.setLineHeight(sp(c, 16));
        t.setLetterSpacing(0.5f / 12);
        t.setTypeface(medium());
        t.setGravity(Gravity.CENTER_VERTICAL);
        t.setCompoundDrawablePadding(dp(c, 4));
        t.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        setBadge(c, t, text, type);
        return t;
    }

    public static void setBadge(Context c, TextView t, String text, int type) {
        t.setText(text);
        int bg, fg, icon = 0;
        switch (type) {
            case BADGE_SUCCESS:
                bg = M3Theme.successContainer(c);
                fg = M3Theme.onSuccessContainer(c);
                icon = R.drawable.ic_check_circle;
                break;
            case BADGE_WARNING:
                bg = M3Theme.warningContainer(c);
                fg = M3Theme.onWarningContainer(c);
                icon = R.drawable.ic_warning;
                break;
            case BADGE_ERROR:
                bg = M3Theme.errorContainer(c);
                fg = M3Theme.onErrorContainer(c);
                icon = R.drawable.ic_error;
                break;
            case BADGE_PRIMARY:
                bg = M3Theme.primaryContainer(c);
                fg = M3Theme.onPrimaryContainer(c);
                break;
            default:
                bg = M3Theme.surfaceContainerHighest(c);
                fg = M3Theme.onSurfaceVariant(c);
                break;
        }
        t.setTextColor(fg);
        t.setCompoundDrawablesRelative(icon != 0 ? icon(c, icon, fg, 16) : null, null, null, null);
        t.setPadding(dp(c, icon != 0 ? 8 : 12), dp(c, 4), dp(c, 12), dp(c, 4));
        t.setBackground(roundRect(bg, dp(c, 8)));
    }

    /** Sets text, drawing each ⚠ as the Material warning icon and each ✓ as the check icon (the characters stay for TalkBack). */
    public static void symbols(TextView t, CharSequence text) {
        Context c = t.getContext();
        SpannableString s = new SpannableString(text);
        int size = Math.round(t.getTextSize() * 1.15f);
        for (int i = 0; i < s.length(); i++) {
            char ch = s.charAt(i);
            if (ch != '⚠' && ch != '✓') continue;
            boolean warn = ch == '⚠';
            Drawable d = c.getDrawable(warn ? R.drawable.ic_warning : R.drawable.ic_check_circle).mutate();
            d.setTint(warn ? M3Theme.warning(c) : M3Theme.success(c));
            d.setBounds(0, 0, size, size);
            s.setSpan(new ImageSpan(d, ImageSpan.ALIGN_CENTER), i, i + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        }
        t.setText(s);
    }

    // -------------------------------------------------------------------------------- Dialogs
    public static AlertDialog dialog(Activity a, String title, String message, String posLabel, final Runnable onPos, String negLabel) {
        return dialog(a, 0, title, message, posLabel, onPos, negLabel);
    }

    /**
     * MD3 basic dialog (280-560dp wide, extra-large corners, surfaceContainerHigh); with an icon, icon and title are centered.
     * Returns the shown dialog (for a dismiss listener).
     */
    public static AlertDialog dialog(Activity a, int iconRes, String title, String message, String posLabel, final Runnable onPos, String negLabel) {
        LinearLayout root = new LinearLayout(a);
        root.setOrientation(LinearLayout.VERTICAL);
        int p = dp(a, 24);
        root.setPadding(p, p, p, p);
        root.setBackground(roundRect(M3Theme.surfaceContainerHigh(a), dp(a, 28)));

        if (iconRes != 0) {
            ImageView iv = new ImageView(a);
            iv.setImageDrawable(icon(a, iconRes, M3Theme.secondary(a), 24));
            iv.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(a, 24), dp(a, 24));
            ilp.gravity = Gravity.CENTER_HORIZONTAL;
            ilp.bottomMargin = dp(a, 16);
            root.addView(iv, ilp);
        }
        TextView tvTitle = headline(a, title);
        tvTitle.setPadding(0, 0, 0, dp(a, 16));
        tvTitle.setAccessibilityHeading(true);
        if (iconRes != 0) tvTitle.setGravity(Gravity.CENTER_HORIZONTAL);
        root.addView(tvTitle);

        ScrollView sv = new ScrollView(a);
        TextView tvMsg = body(a, "");
        symbols(tvMsg, message);
        tvMsg.setTextColor(M3Theme.onSurfaceVariant(a));
        sv.addView(tvMsg);
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1.0f);
        root.addView(sv, slp);

        LinearLayout actions = new LinearLayout(a);
        actions.setOrientation(LinearLayout.HORIZONTAL);
        actions.setGravity(Gravity.END);
        actions.setPadding(0, dp(a, 20), 0, 0);   // 24dp to the visible buttons: their touch target adds 4dp

        final AlertDialog dlg = new AlertDialog.Builder(a).setView(root).create();
        if (dlg.getWindow() != null) dlg.getWindow().setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));

        if (negLabel != null) {
            Button neg = textButton(a, negLabel, v -> dlg.dismiss());
            actions.addView(neg);
        }
        if (posLabel != null) {
            Button pos = filledButton(a, posLabel, v -> {
                dlg.dismiss();
                if (onPos != null) onPos.run();
            });
            LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            plp.setMarginStart(dp(a, 8));
            actions.addView(pos, plp);
        }
        root.addView(actions);
        dlg.show();
        if (dlg.getWindow() != null) {
            int screen = a.getResources().getConfiguration().screenWidthDp;
            int w = Math.max(280, Math.min(560, screen - 48));
            dlg.getWindow().setLayout(dp(a, w), ViewGroup.LayoutParams.WRAP_CONTENT);
        }
        return dlg;
    }

    // -------------------------------------------------------------------------------- Typography (MD3 type scale)
    private static Typeface medium() {
        return Typeface.create(Typeface.DEFAULT, 500, false);
    }

    private static TextView text(Context c, String s, float size, float lineHeight, boolean mediumWeight, float tracking, int color) {
        TextView t = new TextView(c);
        t.setText(s);
        t.setTextSize(size);
        t.setLineHeight(sp(c, lineHeight));
        t.setLetterSpacing(tracking / size);
        t.setTypeface(mediumWeight ? medium() : Typeface.DEFAULT);
        t.setTextColor(color);
        return t;
    }

    /** headlineSmall: 24/32, regular. */
    public static TextView headline(Context c, String s) {
        return text(c, s, 24, 32, false, 0f, M3Theme.onSurface(c));
    }

    /** titleLarge: 22/28, regular. */
    public static TextView titleLarge(Context c, String s) {
        return text(c, s, 22, 28, false, 0f, M3Theme.onSurface(c));
    }

    /** titleMedium: 16/24, medium. */
    public static TextView titleMedium(Context c, String s) {
        return text(c, s, 16, 24, true, 0.15f, M3Theme.onSurface(c));
    }

    /** titleSmall: 14/20, medium. */
    public static TextView titleSmall(Context c, String s) {
        return text(c, s, 14, 20, true, 0.1f, M3Theme.onSurface(c));
    }

    /** A card's short label above its title: labelLarge (14/20, medium) in primary, sentence case. */
    public static TextView eyebrow(Context c, String s) {
        return text(c, s, 14, 20, true, 0.1f, M3Theme.primary(c));
    }

    /** bodyLarge: 16/24. */
    public static TextView bodyLarge(Context c, String s) {
        return text(c, s, 16, 24, false, 0.5f, M3Theme.onSurface(c));
    }

    /** bodyMedium: 14/20. */
    public static TextView body(Context c, String s) {
        return text(c, s, 14, 20, false, 0.25f, M3Theme.onSurface(c));
    }

    /** bodySmall: 12/16, onSurfaceVariant. */
    public static TextView bodySmall(Context c, String s) {
        return text(c, s, 12, 16, false, 0.4f, M3Theme.onSurfaceVariant(c));
    }

    // -------------------------------------------------------------------------------- Progress & divider
    /** MD3 linear progress indicator (give it 4dp height): primary on a surfaceContainerHighest track, themed when indeterminate too. */
    public static ProgressBar progressBar(Context c) {
        ProgressBar bar = new ProgressBar(c, null, android.R.attr.progressBarStyleHorizontal);
        bar.setMax(1000);
        float r = FULL;
        GradientDrawable track = roundRect(M3Theme.surfaceContainerHighest(c), r);
        GradientDrawable prog = roundRect(M3Theme.primary(c), r);
        android.graphics.drawable.ClipDrawable clip = new android.graphics.drawable.ClipDrawable(prog, Gravity.START, android.graphics.drawable.ClipDrawable.HORIZONTAL);
        LayerDrawable layers = new LayerDrawable(new Drawable[]{track, clip});
        layers.setId(0, android.R.id.background);
        layers.setId(1, android.R.id.progress);
        bar.setProgressDrawable(layers);
        bar.setIndeterminateTintList(ColorStateList.valueOf(M3Theme.primary(c)));
        bar.setProgressBackgroundTintList(ColorStateList.valueOf(M3Theme.surfaceContainerHighest(c)));
        return bar;
    }

    public static View divider(Context c) {
        View v = new View(c);
        v.setBackgroundColor(M3Theme.outlineVariant(c));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(c, 1));
        int m = dp(c, 16);
        lp.setMargins(0, m, 0, m);
        v.setLayoutParams(lp);
        return v;
    }

    // -------------------------------------------------------------------------------- Primary tabs
    public interface OnTabSelectedListener {
        void onTabSelected(int index);
    }

    /**
     * MD3 primary tabs: 48dp tabs of equal width, titleSmall labels (primary when selected), a 3dp indicator under the selected
     * label, and a divider under the row. TalkBack hears "tab, selected".
     */
    public static LinearLayout tabs(Context c, String[] labels, int initialIndex, OnTabSelectedListener listener) {
        LinearLayout wrap = new LinearLayout(c);
        wrap.setOrientation(LinearLayout.VERTICAL);
        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setAccessibilityDelegate(new View.AccessibilityDelegate() {
            @Override
            public void onInitializeAccessibilityNodeInfo(View host, AccessibilityNodeInfo info) {
                super.onInitializeAccessibilityNodeInfo(host, info);
                info.setClassName("android.widget.TabWidget");
            }
        });
        final FrameLayout[] tabs = new FrameLayout[labels.length];
        final TextView[] texts = new TextView[labels.length];
        for (int i = 0; i < labels.length; i++) {
            final int index = i;
            FrameLayout tab = new FrameLayout(c);
            tab.setFocusable(true);
            tab.setClickable(true);
            tab.setBackground(new LayerDrawable(new Drawable[] {
                    ripple(new ColorDrawable(Color.TRANSPARENT), alpha(M3Theme.onSurface(c), 0.12f), 0), focusRing(c, dp(c, 8))}));
            tab.setAccessibilityDelegate(new View.AccessibilityDelegate() {
                @Override
                public void onInitializeAccessibilityNodeInfo(View host, AccessibilityNodeInfo info) {
                    super.onInitializeAccessibilityNodeInfo(host, info);
                    info.setClassName("android.app.ActionBar$Tab");
                    info.setSelected(host.isSelected());
                }
            });
            TextView t = titleSmall(c, labels[i]);
            t.setGravity(Gravity.CENTER);
            t.setSingleLine(true);
            tab.addView(t, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.MATCH_PARENT, Gravity.CENTER));
            tabs[i] = tab;
            texts[i] = t;
            tab.setOnClickListener(v -> {
                if (tabs[index].isSelected()) return;
                for (int j = 0; j < tabs.length; j++) styleTab(c, tabs[j], texts[j], j == index);
                if (listener != null) listener.onTabSelected(index);
            });
            row.addView(tab, new LinearLayout.LayoutParams(0, dp(c, 48), 1f));
            styleTab(c, tab, t, i == initialIndex);
        }
        wrap.addView(row);
        View div = new View(c);
        div.setBackgroundColor(M3Theme.outlineVariant(c));
        wrap.addView(div, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(c, 1)));
        return wrap;
    }

    private static void styleTab(Context c, FrameLayout tab, TextView t, boolean active) {
        tab.setSelected(active);
        t.setTextColor(active ? M3Theme.primary(c) : M3Theme.onSurfaceVariant(c));
        if (active) {
            float r = dp(c, 3);
            GradientDrawable ind = new GradientDrawable();
            ind.setColor(M3Theme.primary(c));
            ind.setCornerRadii(new float[] {r, r, r, r, 0, 0, 0, 0});
            LayerDrawable bg = new LayerDrawable(new Drawable[] {ind});
            bg.setLayerGravity(0, Gravity.BOTTOM | Gravity.FILL_HORIZONTAL);
            bg.setLayerHeight(0, dp(c, 3));
            t.setBackground(bg);
        } else {
            t.setBackground(null);
        }
    }
}
