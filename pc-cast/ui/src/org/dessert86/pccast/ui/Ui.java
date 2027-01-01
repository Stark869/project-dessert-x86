package org.dessert86.pccast.ui;

import android.app.Activity;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.Button;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

/** The look both cast apps share: dark surfaces, large round corners, pills, one warm accent and digits of equal width. */
public final class Ui {
    private Ui() {}

    public static final int BG = 0xFF0F1115, SURFACE = 0xFF191C24, CARD = 0xFF1E222B, HIGH = 0xFF2A2E39, FIELD = 0xFF15181F, LINE = 0xFF2F3440;
    public static final int TEXT = 0xFFE8E9F0, DIM = 0xFFA3A8B8;
    public static final int ACCENT = 0xFFF4A261, ON_ACCENT = 0xFF2E1500, ACCENT_BOX = 0xFF4A2511, ON_ACCENT_BOX = 0xFFFFDCC2;
    public static final int GOOD = 0xFF7DD89B, GOOD_BOX = 0xFF173323, BAD = 0xFFF79A92, BAD_BOX = 0xFF4A1B1B, WARN = 0xFFF5C971, WARN_BOX = 0xFF3D2E10;

    public static int dp(Context c, float v) { return Math.round(v * c.getResources().getDisplayMetrics().density); }

    public static GradientDrawable shape(Context c, int fill, float corner, int line) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(fill);
        d.setCornerRadius(dp(c, corner));
        if (line != 0) d.setStroke(Math.max(1, dp(c, 1)), line);
        return d;
    }

    private static Drawable pressable(Context c, Drawable d, float corner) {
        return new RippleDrawable(ColorStateList.valueOf(0x33FFFFFF), d, shape(c, 0xFFFFFFFF, corner, 0));
    }

    public static LinearLayout column(Context c) {
        LinearLayout l = new LinearLayout(c);
        l.setOrientation(LinearLayout.VERTICAL);
        return l;
    }

    public static LinearLayout row(Context c) {
        LinearLayout l = new LinearLayout(c);
        l.setGravity(Gravity.CENTER_VERTICAL);
        return l;
    }

    public static LinearLayout card(Context c, int fill, float pad) {
        LinearLayout l = column(c);
        l.setBackground(shape(c, fill, 24, LINE));
        int p = dp(c, pad);
        l.setPadding(p, p, p, p);
        return l;
    }

    public static TextView text(Context c, String s, float sp, int colour) {
        TextView t = new TextView(c);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(colour);
        return t;
    }

    public static TextView bold(Context c, String s, float sp, int colour) {
        TextView t = text(c, s, sp, colour);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return t;
    }

    public static TextView mono(Context c, String s, float sp, int colour) {
        TextView t = text(c, s, sp, colour);
        t.setTypeface(Typeface.MONOSPACE);
        return t;
    }

    /** A small label in a coloured pill: Ready, Waiting, Streaming. */
    public static TextView chip(Context c, String s, int fill, int colour) {
        TextView t = bold(c, s, 12, colour);
        paintChip(t, s, fill, colour);
        t.setPadding(dp(c, 10), dp(c, 4), dp(c, 10), dp(c, 4));
        return t;
    }

    public static void paintChip(TextView t, String s, int fill, int colour) {
        t.setText(s);
        t.setTextColor(colour);
        t.setBackground(shape(t.getContext(), fill, 99, 0));
    }

    /** A pill-shaped button; `icon` 0 for none. */
    public static Button pill(Context c, String s, int icon, int fill, int colour, float height, View.OnClickListener l) {
        Button b = new Button(c);
        b.setStateListAnimator(null);
        b.setAllCaps(false);
        b.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        b.setTextSize(height >= 48 ? 16 : 14);
        b.setMinWidth(0); b.setMinimumWidth(0); b.setMinHeight(0); b.setMinimumHeight(0);
        b.setSingleLine();
        b.setGravity(Gravity.CENTER);
        b.setHeight(dp(c, height));
        paintPill(b, s, icon, fill, colour);
        b.setPadding(dp(c, height / 2.6f), 0, dp(c, height / 2.6f), 0);
        b.setOnClickListener(l);
        return b;
    }

    public static void paintPill(Button b, String s, int icon, int fill, int colour) {
        Context c = b.getContext();
        b.setText(s);
        b.setTextColor(colour);
        int left = b.getPaddingLeft(), right = b.getPaddingRight();
        b.setBackground(pressable(c, shape(c, fill, 99, 0), 99));
        b.setPadding(left, 0, right, 0);
        if (icon == 0) { b.setCompoundDrawables(null, null, null, null); return; }
        // The picture belongs beside the words, not at the far end of a wide button: it is part of the text.
        Drawable d = c.getDrawable(icon).mutate();
        d.setTint(colour);
        int size = (int) (b.getTextSize() * 1.25f);
        d.setBounds(0, 0, size, size);
        android.text.SpannableString t = new android.text.SpannableString("\u00A0  " + s);
        t.setSpan(new android.text.style.ImageSpan(d, android.text.style.DynamicDrawableSpan.ALIGN_CENTER), 0, 1, 0);
        b.setText(t);
        b.setContentDescription(s);
    }

    /** A round button with only a picture; `name` is what a screen reader says. */
    public static ImageButton round(Context c, int icon, String name, int fill, int colour, View.OnClickListener l) {
        ImageButton b = new ImageButton(c);
        b.setImageResource(icon);
        b.setImageTintList(ColorStateList.valueOf(colour));
        b.setBackground(pressable(c, shape(c, fill, 99, 0), 99));
        b.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        int p = dp(c, 10);
        b.setPadding(p, p, p, p);
        b.setContentDescription(name);
        b.setTooltipText(name);
        b.setOnClickListener(l);
        return b;
    }

    public static ImageView icon(Context c, int icon, int colour) {
        ImageView v = new ImageView(c);
        v.setImageResource(icon);
        if (colour != 0) v.setImageTintList(ColorStateList.valueOf(colour));
        return v;
    }

    /** A picture in a coloured disc, as in the rows of checks. */
    public static ImageView disc(Context c, int icon, int fill, int colour, float corner) {
        ImageView v = icon(c, icon, colour);
        int p = dp(c, 9);
        v.setPadding(p, p, p, p);
        v.setBackground(shape(c, fill, corner, 0));
        return v;
    }

    /** One choice out of a few, side by side in one pill. */
    public static LinearLayout choice(Context c, String[] names, int chosen, Picked p) {
        LinearLayout l = row(c);
        l.setBackground(shape(c, FIELD, 99, LINE));
        int pad = dp(c, 2);
        l.setPadding(pad, pad, pad, pad);
        for (int i = 0; i < names.length; i++) {
            final int n = i;
            boolean on = i == chosen;
            Button b = pill(c, names[i], 0, on ? ACCENT_BOX : 0, on ? ON_ACCENT_BOX : DIM, 34, v -> p.picked(n));
            b.setSelected(on);
            l.addView(b);
        }
        return l;
    }
    public interface Picked { void picked(int index); }

    public static LinearLayout.LayoutParams wide(Context c, float top) { return at(c, -1, -2, 0, top); }
    public static LinearLayout.LayoutParams wrap(Context c, float top) { return at(c, -2, -2, 0, top); }
    /** Width and height in dp, or -1 (fill) and -2 (wrap). */
    public static LinearLayout.LayoutParams at(Context c, float w, float h, float left, float top) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(w < 0 ? (int) w : dp(c, w), h < 0 ? (int) h : dp(c, h));
        p.leftMargin = dp(c, left);
        p.topMargin = dp(c, top);
        return p;
    }
    public static LinearLayout.LayoutParams share(Context c, float left, float top) {
        LinearLayout.LayoutParams p = at(c, 0, -2, left, top);
        p.weight = 1;
        return p;
    }

    /** Keeps the content clear of the status bar, the window's title bar, a camera hole and the keyboard. */
    public static void keepClear(View v) {
        final int l = v.getPaddingLeft(), t = v.getPaddingTop(), r = v.getPaddingRight(), b = v.getPaddingBottom();
        v.setOnApplyWindowInsetsListener((view, insets) -> {
            android.graphics.Insets i = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
            view.setPadding(l + i.left, t + i.top, r + i.right, b + i.bottom);
            return insets;
        });
    }

    public static void darkBars(Activity a) {
        a.getWindow().getDecorView().setBackgroundColor(BG);
        android.view.WindowInsetsController w = a.getWindow().getInsetsController();
        if (w != null) w.setSystemBarsAppearance(0, android.view.WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                | android.view.WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS);
    }

    public static void detach(View v) { if (v != null && v.getParent() != null) ((ViewGroup) v.getParent()).removeView(v); }
}
