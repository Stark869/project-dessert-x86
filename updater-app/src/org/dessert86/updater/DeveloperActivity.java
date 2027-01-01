package org.dessert86.updater;

import android.app.Activity;
import android.os.Bundle;
import android.text.InputType;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.dessert86.updater.ui.Columns;
import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;

/** Developer settings, opened from the end of the Settings page: where updates come from, and the options of dessert.cfg that are for development. */
public class DeveloperActivity extends Activity {
    private static final String CHANGES = "changes";
    private BootOptions options;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        M3Theme.applyWindowTheme(this);
        LinearLayout contentCol = new LinearLayout(this);
        contentCol.setOrientation(LinearLayout.VERTICAL);
        contentCol.setPadding(0, M3.dp(this, 16), 0, M3.dp(this, 24));
        ApplyBar apply = new ApplyBar(this);
        View appBar = M3.topAppBar(this, getString(R.string.settings_developer_settings), apply.status, R.drawable.ic_arrow_back, getString(R.string.dev_back), v -> finish(), apply.undo, apply.apply, apply.restart);

        // What this page is
        LinearLayout warnCard = M3.card(this, 24);
        warnCard.setBackground(M3.roundRectBorder(M3Theme.warningContainer(this), M3Theme.warning(this), M3.dp(this, 1), M3.dp(this, 20)));

        TextView warnEyebrow = M3.eyebrow(this, getString(R.string.dev_for_development));
        warnEyebrow.setTextColor(M3Theme.onWarningContainer(this));
        warnCard.addView(warnEyebrow);

        TextView warnTitle = M3.titleLarge(this, getString(R.string.dev_proceed_with_caution));
        warnTitle.setTextColor(M3Theme.onWarningContainer(this));
        warnTitle.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 8));
        warnCard.addView(warnTitle);

        TextView warn = M3.body(this, getString(R.string.dev_warning));
        warn.setTextColor(M3Theme.onWarningContainer(this));
        warnCard.addView(warn);
        contentCol.addView(warnCard);
        addMarginBottom(warnCard, 16);

        // Where updates come from
        LinearLayout sourceCard = card(getString(R.string.dev_update_source), getString(R.string.dev_release_repository));
        TextView srcDesc = M3.body(this, getString(R.string.dev_source_description));
        srcDesc.setPadding(0, 0, 0, M3.dp(this, 16));
        sourceCard.addView(srcDesc);

        final EditText src = new EditText(this);
        src.setSingleLine(true);
        src.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        src.setText(Prefs.source(this));
        src.setHint(getString(R.string.dev_repository_hint));
        sourceCard.addView(M3.textField(this, getString(R.string.dev_repository), src));

        final TextView srcMsg = M3.bodySmall(this, "");
        srcMsg.setPadding(0, M3.dp(this, 8), 0, 0);
        srcMsg.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);

        ViewGroup btnRow = M3.buttonRow(this);
        btnRow.setPadding(0, M3.dp(this, 12), 0, 0);

        Button saveBtn = M3.filledButton(this, getString(R.string.dev_save_source), v -> {
            String s = src.getText().toString().trim();
            if (!Prefs.validSource(s)) {
                srcMsg.setText(getString(R.string.dev_enter_owner_name));
                srcMsg.setTextColor(M3Theme.error(this));
                return;
            }
            Prefs.get(this).edit().putString(Prefs.SOURCE, s.equals(BuildInfo.DEFAULT_REPO) ? "" : s).apply();
            M3.symbols(srcMsg, getString(R.string.dev_saved));
            srcMsg.setTextColor(M3Theme.success(this));
        });

        Button defBtn = M3.outlinedButton(this, getString(R.string.dev_restore_default), v -> {
            Prefs.get(this).edit().remove(Prefs.SOURCE).apply();
            src.setText(Prefs.source(this));
            srcMsg.setText(BuildInfo.DEFAULT_REPO.isEmpty() ? getString(R.string.dev_no_default_source) : getString(R.string.dev_restored_default_source));
            srcMsg.setTextColor(M3Theme.onSurfaceVariant(this));
        });

        btnRow.addView(saveBtn);
        btnRow.addView(defBtn);
        sourceCard.addView(btnRow);
        sourceCard.addView(srcMsg);
        contentCol.addView(sourceCard);
        addMarginBottom(sourceCard, 16);

        Columns cards = new Columns(this, 1);
        contentCol.addView(cards);
        options = new BootOptions(this, true, cards, 0, apply, saved == null ? null : saved.getBundle(CHANGES));
        setContentView(M3.screen(this, appBar, contentCol, 720));
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putBundle(CHANGES, options.changes());
    }

    private void addMarginBottom(View v, int dp) {
        LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) v.getLayoutParams();
        if (lp == null) lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = M3.dp(this, dp);
        v.setLayoutParams(lp);
    }

    private LinearLayout card(String label, String title) {
        LinearLayout card = M3.card(this, 24);
        card.addView(M3.eyebrow(this, label));
        TextView t = M3.titleLarge(this, title);
        t.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 8));
        card.addView(t);
        return card;
    }
}
