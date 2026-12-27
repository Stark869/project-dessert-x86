package org.dessert86.updater.ui;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Small MD3-style charts for the main page: a circular gauge (RAM) and a linear usage bar (storage). Both follow the M3 Expressive
 * progress indicators: rounded ends, a gap between the used part and the track, primary color (error from 90% up), and they move
 * to a new value with the emphasized easing. A legend row (dot, label, value) goes with them.
 */
public final class Charts {
    private Charts() {}

    /** At or above this share the used part turns to the error color. */
    public static final float HIGH = 0.9f;

    private static float sp(Context c, float v) {
        return android.util.TypedValue.applyDimension(android.util.TypedValue.COMPLEX_UNIT_SP, v, c.getResources().getDisplayMetrics());
    }

    private static int usedColor(Context c, float f) {
        return f >= HIGH ? M3Theme.error(c) : M3Theme.primary(c);
    }

    /** Animates from the shown value to the new one (600ms, emphasized), or jumps when nothing was shown yet. */
    private abstract static class Animated extends View {
        float shown = -1f;
        private ValueAnimator an;

        Animated(Context c) { super(c); }

        public void setValue(float f) {
            f = Math.max(0f, Math.min(1f, f));
            if (an != null) an.cancel();
            if (shown < 0f || !isAttachedToWindow()) { shown = f; invalidate(); return; }
            if (Math.abs(f - shown) < 0.002f) return;
            an = ValueAnimator.ofFloat(shown, f);
            an.setDuration(600);
            an.setInterpolator(M3.EMPHASIZED);
            an.addUpdateListener(v -> { shown = (float) v.getAnimatedValue(); invalidate(); });
            an.start();
        }
    }

    /** A circular gauge: a 12dp ring with the share in the middle (headlineSmall) and a label under it. */
    public static final class Ring extends Animated {
        private final Paint track = new Paint(Paint.ANTI_ALIAS_FLAG), used = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint big = new Paint(Paint.ANTI_ALIAS_FLAG), small = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final RectF oval = new RectF();
        private final float stroke, gapPx;
        private String label = "";

        public Ring(Context c, String label) {
            super(c);
            this.label = label;
            stroke = M3.dp(c, 12);
            gapPx = M3.dp(c, 4);
            for (Paint p : new Paint[] {track, used}) {
                p.setStyle(Paint.Style.STROKE);
                p.setStrokeWidth(stroke);
                p.setStrokeCap(Paint.Cap.ROUND);
            }
            track.setColor(M3Theme.secondaryContainer(c));
            big.setColor(M3Theme.onSurface(c));
            big.setTextAlign(Paint.Align.CENTER);
            big.setTypeface(Typeface.create(Typeface.DEFAULT, 500, false));
            big.setTextSize(sp(c, 24));
            small.setColor(M3Theme.onSurfaceVariant(c));
            small.setTextAlign(Paint.Align.CENTER);
            small.setTextSize(sp(c, 12));
            small.setLetterSpacing(0.4f / 12);
            setLayoutParams(new LinearLayout.LayoutParams(M3.dp(c, 112), M3.dp(c, 112)));
        }

        @Override
        protected void onDraw(Canvas cv) {
            float f = Math.max(0f, shown);
            float s = Math.min(getWidth(), getHeight()), half = stroke / 2f;
            float left = (getWidth() - s) / 2f, top = (getHeight() - s) / 2f;
            oval.set(left + half, top + half, left + s - half, top + s - half);
            float sweep = 360f * f;
            used.setColor(usedColor(getContext(), f));
            // round caps reach half the stroke past each arc end: offset the track by the 4dp gap plus both caps, on both sides
            float radius = oval.width() / 2f;
            float off = (float) Math.toDegrees((gapPx + stroke) / radius);
            if (f <= 0.001f) {
                cv.drawArc(oval, 0, 360, false, track);
            } else if (f >= 0.999f) {
                cv.drawArc(oval, 0, 360, false, used);
            } else {
                float trackSweep = 360f - sweep - 2 * off;
                if (trackSweep > 0) cv.drawArc(oval, -90f + sweep + off, trackSweep, false, track);
                cv.drawArc(oval, -90f, Math.max(0.1f, sweep), false, used);
            }
            float cx = getWidth() / 2f, cy = getHeight() / 2f;
            cv.drawText(Math.round(f * 100) + "%", cx, cy + big.getTextSize() * 0.2f, big);
            cv.drawText(label, cx, cy + big.getTextSize() * 0.2f + small.getTextSize() * 1.5f, small);
        }
    }

    /** A linear usage bar, 12dp tall: the used part, a 4dp gap, the track, and a stop dot at the end. */
    public static final class Bar extends Animated {
        private final Paint track = new Paint(Paint.ANTI_ALIAS_FLAG), used = new Paint(Paint.ANTI_ALIAS_FLAG),
                stop = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final RectF r = new RectF();
        private final float h, gap, dot;

        public Bar(Context c) {
            super(c);
            h = M3.dp(c, 12);
            gap = M3.dp(c, 4);
            dot = M3.dp(c, 4);
            track.setColor(M3Theme.secondaryContainer(c));
            setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, (int) h));
        }

        @Override
        protected void onMeasure(int w, int hs) {
            setMeasuredDimension(MeasureSpec.getSize(w), (int) h);
        }

        @Override
        protected void onDraw(Canvas cv) {
            float f = Math.max(0f, shown), w = getWidth(), rad = h / 2f;
            float end = f * w;
            int col = usedColor(getContext(), f);
            used.setColor(col);
            stop.setColor(col);
            if (f >= 0.999f) {
                r.set(0, 0, w, h);
                cv.drawRoundRect(r, rad, rad, used);
                return;
            }
            float tStart = f <= 0.001f ? 0 : Math.max(end + gap, h + gap);
            r.set(tStart, 0, w, h);
            if (r.width() > 0) cv.drawRoundRect(r, rad, rad, track);
            if (f > 0.001f) {
                r.set(0, 0, Math.max(end, h), h);
                cv.drawRoundRect(r, rad, rad, used);
            }
            float sx = w - rad;
            if (sx - dot > tStart) cv.drawCircle(sx, h / 2f, dot / 2f, stop);
        }
    }

    /** A legend line: an 8dp dot (none when dotColor is 0), the label in onSurfaceVariant, and the value (titleSmall) at the end. */
    public static final class Legend {
        public final LinearLayout view;
        public final TextView value;

        public Legend(Context c, int dotColor, String label) {
            view = new LinearLayout(c);
            view.setOrientation(LinearLayout.HORIZONTAL);
            view.setGravity(Gravity.CENTER_VERTICAL);
            view.setPadding(0, M3.dp(c, 4), 0, M3.dp(c, 4));
            View d = new View(c);
            GradientDrawable g = new GradientDrawable();
            g.setShape(GradientDrawable.OVAL);
            g.setColor(dotColor);
            d.setBackground(dotColor == 0 ? null : g);
            LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(M3.dp(c, 8), M3.dp(c, 8));
            dlp.setMarginEnd(M3.dp(c, 8));
            view.addView(d, dlp);
            TextView l = M3.body(c, label);
            l.setTextColor(M3Theme.onSurfaceVariant(c));
            view.addView(l, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            value = M3.titleSmall(c, "");
            view.addView(value);
        }
    }
}
