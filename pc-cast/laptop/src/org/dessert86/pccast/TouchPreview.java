package org.dessert86.pccast;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.View;

import org.dessert86.pccast.ui.Ui;

/** A small screen that shows where the phone last touched this one. */
final class TouchPreview extends View {
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);

    TouchPreview(Context c) { super(c); setBackground(Ui.shape(c, Ui.FIELD, 18, Ui.LINE)); }

    @Override protected void onDraw(Canvas c) {
        int w = getWidth(), h = getHeight(), step = Ui.dp(getContext(), 22);
        p.setColor(Ui.LINE);
        for (int y = step; y < h; y += step) for (int x = step; x < w; x += step) c.drawCircle(x, y, Ui.dp(getContext(), 1), p);
        if (Session.lastX < 0) return;
        float x = Session.lastX * w / 1000f, y = Session.lastY * h / 1000f;
        boolean down = Session.lastAction != Proto.ACTION_UP;
        p.setColor(Ui.ACCENT);
        if (Session.crosshair) { c.drawRect(x - 1, 0, x + 1, h, p); c.drawRect(0, y - 1, w, y + 1, p); }
        p.setAlpha(down ? 90 : 40);
        c.drawCircle(x, y, Ui.dp(getContext(), 20), p);
        p.setAlpha(down ? 255 : 140);
        c.drawCircle(x, y, Ui.dp(getContext(), 7), p);
    }
}
