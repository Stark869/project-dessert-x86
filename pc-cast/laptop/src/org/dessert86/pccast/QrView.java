package org.dessert86.pccast;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.View;

/** The QR code on white, with the four modules of white around it that a reader needs. */
final class QrView extends View {
    private final Paint white = new Paint(Paint.ANTI_ALIAS_FLAG), black = new Paint();
    private boolean[][] code;
    private String text;

    QrView(Context c) {
        super(c);
        white.setColor(0xFFFFFFFF);
        black.setColor(0xFF101216);
        setContentDescription("QR code for the Dessert Cast app");
    }

    void show(String s) {
        if (s == null ? text == null : s.equals(text)) return;
        text = s;
        code = s == null ? null : QrEncoder.encode(s);
        invalidate();
    }

    @Override protected void onDraw(Canvas c) {
        int size = Math.min(getWidth(), getHeight());
        float round = size * 0.07f;
        c.drawRoundRect(0, 0, size, size, round, round, white);
        if (code == null) return;
        int cell = size / (code.length + 8), left = (size - cell * code.length) / 2;     // whole pixels, so every edge is sharp
        for (int y = 0; y < code.length; y++)
            for (int x = 0; x < code.length; x++)
                if (code[y][x]) c.drawRect(left + x * cell, left + y * cell, left + (x + 1) * cell, left + (y + 1) * cell, black);
    }
}
