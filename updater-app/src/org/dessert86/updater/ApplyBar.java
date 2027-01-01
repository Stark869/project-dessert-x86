package org.dessert86.updater;

import android.app.Activity;
import android.provider.Settings;
import android.view.View;
import android.widget.Button;
import android.widget.TextView;

import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;

/**
 * The header's part for changed settings, in sight wherever the page is scrolled: "Undo" and "Apply" while there are changes, then "Restart
 * now" until the laptop was restarted. One line under the title says which. BootOptions drives it.
 */
final class ApplyBar {
    /** Android's count of starts when settings were last saved: the same number now means that they still wait for a restart. */
    private static final String SAVED_IN_START = "settings_saved_in_start";

    private final Activity a;
    final TextView status;
    final Button undo, apply, restart;
    private Runnable onUndo, onApply;
    private int changes;
    private boolean working, invalid;
    private String error;

    ApplyBar(Activity a) {
        this.a = a;
        status = M3.bodySmall(a, "");
        status.setSingleLine(true);
        status.setEllipsize(android.text.TextUtils.TruncateAt.END);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        undo = M3.textButton(a, a.getString(R.string.apply_undo), v -> { if (onUndo != null) onUndo.run(); });
        apply = M3.filledButton(a, a.getString(R.string.apply_apply), v -> { if (onApply != null) onApply.run(); });
        restart = M3.filledButton(a, a.getString(R.string.boot_restart_now), v -> confirmRestart());
        show();
    }

    void actions(Runnable undo, Runnable apply) { onUndo = undo; onApply = apply; }

    /** changes: how many settings differ from what is saved; invalid: one of them cannot be saved. */
    void set(int changes, boolean invalid, boolean working) {
        if (changes != this.changes) error = null;
        this.changes = changes;
        this.invalid = invalid;
        this.working = working;
        show();
    }

    void failed(String why) { error = why; show(); }

    void saved() {
        error = null;
        Prefs.get(a).edit().putInt(SAVED_IN_START, start()).apply();
        show();
    }

    private int start() { return Settings.Global.getInt(a.getContentResolver(), Settings.Global.BOOT_COUNT, 0); }

    void show() {
        boolean waits = Prefs.get(a).getInt(SAVED_IN_START, -1) == start();
        undo.setVisibility(changes > 0 ? View.VISIBLE : View.GONE);
        apply.setVisibility(changes > 0 ? View.VISIBLE : View.GONE);
        restart.setVisibility(changes == 0 && waits ? View.VISIBLE : View.GONE);
        M3.setButtonEnabled(undo, !working);
        M3.setButtonEnabled(apply, !working && !invalid);
        M3.setButtonEnabled(restart, !working);
        String s = error != null ? error : working && changes > 0 ? a.getString(R.string.boot_saving)
                : invalid ? a.getString(R.string.apply_one_value_invalid)
                : changes > 0 ? (changes == 1 ? a.getString(R.string.apply_one_change_not_applied)
                        : a.getString(R.string.apply_changes_not_applied, changes))
                : waits ? a.getString(R.string.apply_saved_restart) : "";
        status.setTextColor(error != null || invalid ? M3Theme.error(a) : M3Theme.onSurfaceVariant(a));
        if (!s.contentEquals(status.getText())) status.setText(s);
        status.setVisibility(s.isEmpty() ? View.GONE : View.VISIBLE);
    }

    private void confirmRestart() {
        M3.dialog(a, a.getString(R.string.boot_restart_dialog_title), a.getString(R.string.boot_restart_dialog_body), a.getString(R.string.boot_restart), () -> new Thread(() -> {
            try {
                Root.call(a, "reboot", null, null);
            } catch (Exception e) {
                a.runOnUiThread(() -> failed(a.getString(R.string.boot_restart_failed, e.getMessage())));
            }
        }).start(), a.getString(R.string.boot_cancel));
    }
}
