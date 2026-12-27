// Project Dessert x86: a copy of updater-app/src/org/dessert86/updater/ui/M3Theme.java (the Updater's look) with only the package and R changed.
// Edit the Updater's file and re-copy: tools/test_m3_copy.sh fails when they differ.
package org.dessert86.ui;

import android.app.Activity;
import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Color;
import android.os.Build;
import android.view.Window;
import android.view.WindowInsetsController;

/**
 * Material Design 3 color roles and window theming.
 * By default the app uses Project Dessert's own scheme (the baseline colors below, taken from the banner: cream surfaces, deep
 * teal-green text, mint and aqua accents). With "Use the system colors" on (Settings > Appearance, SYSTEM_COLORS):
 * Android 14+ (API 34): the system's own role colors (system_surface_container_high_light, ...), which follow the wallpaper and the
 * user's contrast setting. Android 12-13: the same MD3 tones mixed from the system tonal palettes (system_neutral1_50 is tone 95,
 * _100 tone 90, ...: surfaces need the tones in between). Older, or no dynamic color: the Dessert scheme.
 */
public final class M3Theme {
    private M3Theme() {}

    /** The settings key of "Use the system colors" (in the app's "settings" preferences; off = the Dessert scheme). */
    public static final String SYSTEM_COLORS = "system_colors";

    public static boolean systemColors(Context c) {
        return c.getSharedPreferences("settings", Context.MODE_PRIVATE).getBoolean(SYSTEM_COLORS, false);
    }

    public static boolean isDark(Context c) {
        int uiMode = c.getResources().getConfiguration().uiMode;
        return (uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
    }

    /**
     * Edge to edge on every version (Android 15+ enforces it for targetSdk 35): the bars are transparent, the activity pads its
     * content by the system bar insets (M3.edgeToEdge), and the bar icons follow light/dark.
     */
    @SuppressWarnings("deprecation")
    public static void applyWindowTheme(Activity a) {
        Window w = a.getWindow();
        w.setDecorFitsSystemWindows(false);
        if (Build.VERSION.SDK_INT < 35) {
            w.setStatusBarColor(Color.TRANSPARENT);
            w.setNavigationBarColor(Color.TRANSPARENT);
        }
        WindowInsetsController ic = w.getInsetsController();
        if (ic != null) {
            int mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
            ic.setSystemBarsAppearance(isDark(a) ? 0 : mask, mask);
        }
    }

    // ---------------------------------------------------------------- role lookup
    /** Tonal palette steps on Android 12+: system_<palette>_<step> is this tone. */
    private static final int[] STEPS = {0, 10, 50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000};
    private static final int[] TONES = {100, 99, 95, 90, 80, 70, 60, 50, 40, 30, 20, 10, 0};

    private static int res(Context c, String name) {
        try {
            int id = c.getResources().getIdentifier(name, "color", "android");
            return id != 0 ? c.getColor(id) : 0;
        } catch (Exception e) {
            return 0;
        }
    }

    /** Tone t (0-100) of a system palette (neutral1, neutral2, accent1, accent2), mixed from the two nearest steps; 0 if missing. */
    private static int tone(Context c, String palette, int t) {
        for (int i = 0; i < TONES.length - 1; i++) {
            int hi = TONES[i], lo = TONES[i + 1];
            if (t > hi || t < lo) continue;
            int a = res(c, "system_" + palette + "_" + STEPS[i]), b = res(c, "system_" + palette + "_" + STEPS[i + 1]);
            if (a == 0 || b == 0) return 0;
            if (t == hi) return a;
            if (t == lo) return b;
            return mix(a, b, (hi - t) / (float) (hi - lo));
        }
        return 0;
    }

    private static int mix(int a, int b, float f) {
        return Color.rgb(
                Math.round(Color.red(a) + (Color.red(b) - Color.red(a)) * f),
                Math.round(Color.green(a) + (Color.green(b) - Color.green(a)) * f),
                Math.round(Color.blue(a) + (Color.blue(b) - Color.blue(a)) * f));
    }

    /**
     * A color role: the Dessert scheme's color, or with the system colors on: system_&lt;role&gt;_light/_dark on API 34+, else tone
     * lightTone/darkTone of the palette on API 31+, else the Dessert color.
     */
    private static int role(Context c, String role, String palette, int lightTone, int darkTone, String lightBase, String darkBase) {
        boolean dark = isDark(c);
        if (!systemColors(c)) return Color.parseColor(dark ? darkBase : lightBase);
        if (Build.VERSION.SDK_INT >= 34) {
            int v = res(c, "system_" + role + (dark ? "_dark" : "_light"));
            if (v != 0) return v;
        }
        if (Build.VERSION.SDK_INT >= 31) {
            int v = tone(c, palette, dark ? darkTone : lightTone);
            if (v != 0) return v;
        }
        return Color.parseColor(dark ? darkBase : lightBase);
    }

    // ---------------------------------------------------------------- surfaces
    public static int surface(Context c) {
        return role(c, "surface", "neutral1", 98, 6, "#FBFAF5", "#0F1514");
    }

    public static int surfaceContainerLowest(Context c) {
        return role(c, "surface_container_lowest", "neutral1", 100, 4, "#FFFFFF", "#0A0F0E");
    }

    public static int surfaceContainerLow(Context c) {
        return role(c, "surface_container_low", "neutral1", 96, 10, "#F5F4EE", "#171D1C");
    }

    public static int surfaceContainer(Context c) {
        return role(c, "surface_container", "neutral1", 94, 12, "#EFEEE7", "#1B2120");
    }

    public static int surfaceContainerHigh(Context c) {
        return role(c, "surface_container_high", "neutral1", 92, 17, "#E9E8E1", "#252B2A");
    }

    public static int surfaceContainerHighest(Context c) {
        return role(c, "surface_container_highest", "neutral1", 90, 22, "#E3E3DB", "#303635");
    }

    public static int onSurface(Context c) {
        return role(c, "on_surface", "neutral1", 10, 90, "#152928", "#DEE4E1");
    }

    public static int onSurfaceVariant(Context c) {
        return role(c, "on_surface_variant", "neutral2", 30, 80, "#404A47", "#BFC9C5");
    }

    public static int outline(Context c) {
        return role(c, "outline", "neutral2", 50, 60, "#707A76", "#89938F");
    }

    public static int outlineVariant(Context c) {
        return role(c, "outline_variant", "neutral2", 80, 30, "#C0C9C4", "#3F4946");
    }

    // ---------------------------------------------------------------- accents
    public static int primary(Context c) {
        return role(c, "primary", "accent1", 40, 80, "#3D6A5B", "#A3D0BE");
    }

    public static int onPrimary(Context c) {
        return role(c, "on_primary", "accent1", 100, 20, "#FFFFFF", "#073729");
    }

    public static int primaryContainer(Context c) {
        return role(c, "primary_container", "accent1", 90, 30, "#D5E7D7", "#254F42");
    }

    public static int onPrimaryContainer(Context c) {
        return role(c, "on_primary_container", "accent1", 10, 90, "#0F2A22", "#BFECD9");
    }

    public static int secondary(Context c) {
        return role(c, "secondary", "accent2", 40, 80, "#4A6463", "#B0CCCB");
    }

    public static int secondaryContainer(Context c) {
        return role(c, "secondary_container", "accent2", 90, 30, "#C9E3E2", "#334B4A");
    }

    public static int onSecondaryContainer(Context c) {
        return role(c, "on_secondary_container", "accent2", 10, 90, "#062020", "#CCE8E7");
    }

    // ---------------------------------------------------------------- status colors (static: they keep their meaning on any wallpaper)
    public static int success(Context c) {
        return isDark(c) ? Color.parseColor("#6DD58C") : Color.parseColor("#146C2E");
    }

    public static int successContainer(Context c) {
        return isDark(c) ? Color.parseColor("#0F5223") : Color.parseColor("#C4EED0");
    }

    public static int onSuccessContainer(Context c) {
        return isDark(c) ? Color.parseColor("#C4EED0") : Color.parseColor("#00210B");
    }

    public static int warning(Context c) {
        return isDark(c) ? Color.parseColor("#FFBA38") : Color.parseColor("#8D5E00");
    }

    public static int warningContainer(Context c) {
        return isDark(c) ? Color.parseColor("#583E00") : Color.parseColor("#FFDF99");
    }

    public static int onWarningContainer(Context c) {
        return isDark(c) ? Color.parseColor("#FFDF99") : Color.parseColor("#261900");
    }

    public static int error(Context c) {
        return isDark(c) ? Color.parseColor("#FFB4AB") : Color.parseColor("#BA1A1A");
    }

    public static int errorContainer(Context c) {
        return isDark(c) ? Color.parseColor("#93000A") : Color.parseColor("#FFDAD6");
    }

    public static int onErrorContainer(Context c) {
        return isDark(c) ? Color.parseColor("#FFDAD6") : Color.parseColor("#410002");
    }
}
