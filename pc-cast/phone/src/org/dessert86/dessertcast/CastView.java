package org.dessert86.dessertcast;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.util.Log;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.widget.FrameLayout;

import org.dessert86.pccast.Proto;
import org.dessert86.pccast.ui.Ui;

import java.nio.ByteBuffer;

/**
 * The laptop's picture in its own shape on black. In touch mode a finger on the picture is a finger on the laptop, in thousandths of
 * the picture's size, and one on the black bars is nothing. In zoom mode two fingers enlarge and one moves the picture, and the laptop
 * notices nothing. The picture keeps its zoom when going back to touch mode: small buttons are then easy to hit.
 */
final class CastView extends FrameLayout implements SurfaceHolder.Callback {
    private static final String TAG = "DessertCast";

    interface Touches { void touch(int action, int x, int y); }

    private final SurfaceView picture;
    private final Dot dot;
    private final ScaleGestureDetector pinch;
    private Touches touches;
    private boolean zoomMode, fingerDown;
    private float lastX, lastY;
    private int activeFinger = -1;

    private volatile int width = 16, height = 9;
    /** Guards the decoder: pictures come on the reading thread, the surface comes and goes on the drawing one. */
    private final Object lock = new Object();
    private Surface surface;
    private byte[] config;
    private MediaCodec decoder;
    private boolean needWhole = true;
    volatile long shown, dropped;

    CastView(Context c) {
        super(c);
        setBackgroundColor(0xFF000000);
        picture = new SurfaceView(c);
        picture.getHolder().addCallback(this);
        picture.setContentDescription("The laptop's screen");
        addView(picture);
        dot = new Dot(c);
        addView(dot, new LayoutParams(-1, -1));
        pinch = new ScaleGestureDetector(c, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override public boolean onScale(ScaleGestureDetector d) { zoom(d.getScaleFactor(), d.getFocusX(), d.getFocusY()); return true; }
        });
    }

    void setTouches(Touches t) { touches = t; }

    void setZoomMode(boolean on) { lift(); zoomMode = on; }
    boolean zoomMode() { return zoomMode; }

    void setSource(int w, int h) {
        if (w <= 0 || h <= 0) return;
        width = w; height = h;
        post(this::requestLayout);
    }

    @Override protected void onMeasure(int ws, int hs) {
        super.onMeasure(ws, hs);
        int w = getMeasuredWidth(), h = getMeasuredHeight();
        float s = Math.min((float) w / width, (float) h / height);
        picture.measure(MeasureSpec.makeMeasureSpec(Math.round(width * s), MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(Math.round(height * s), MeasureSpec.EXACTLY));
    }

    @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
        dot.layout(0, 0, r - l, b - t);
        int pw = picture.getMeasuredWidth(), ph = picture.getMeasuredHeight(), x = (r - l - pw) / 2, y = (b - t - ph) / 2;
        picture.layout(x, y, x + pw, y + ph);
        if (changed) { picture.setScaleX(1); picture.setScaleY(1); picture.setTranslationX(0); picture.setTranslationY(0); }
    }

    // ---- fingers ----

    private void zoom(float by, float x, float y) {
        float old = picture.getScaleX(), now = Math.max(1, Math.min(5, old * by)), f = now / old;
        float cx = picture.getLeft() + picture.getWidth() / 2f, cy = picture.getTop() + picture.getHeight() / 2f;
        picture.setScaleX(now);
        picture.setScaleY(now);
        place((picture.getTranslationX() + cx - x) * f + x - cx, (picture.getTranslationY() + cy - y) * f + y - cy);
    }

    /** Moves the picture, but never so far that an edge of it is inside the screen without need. */
    private void place(float x, float y) {
        float mx = Math.max(0, (picture.getWidth() * picture.getScaleX() - getWidth()) / 2), my = Math.max(0, (picture.getHeight() * picture.getScaleY() - getHeight()) / 2);
        picture.setTranslationX(Math.max(-mx, Math.min(mx, x)));
        picture.setTranslationY(Math.max(-my, Math.min(my, y)));
    }

    @Override public boolean onInterceptTouchEvent(MotionEvent e) { return true; }

    @Override public boolean onTouchEvent(MotionEvent e) {
        if (zoomMode) {
            pinch.onTouchEvent(e);
            int a = e.getActionMasked();
            if (a == MotionEvent.ACTION_MOVE && e.getPointerCount() == 1 && !pinch.isInProgress() && activeFinger == e.getPointerId(0))
                place(picture.getTranslationX() + e.getX() - lastX, picture.getTranslationY() + e.getY() - lastY);
            activeFinger = e.getPointerId(0);
            if (a == MotionEvent.ACTION_POINTER_UP || a == MotionEvent.ACTION_UP) activeFinger = -1;
            lastX = e.getX(); lastY = e.getY();
            return true;
        }
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                if (!inside(e.getX(), e.getY())) return true;
                fingerDown = true;
                activeFinger = e.getPointerId(0);
                tell(Proto.ACTION_DOWN, e.getX(), e.getY());
                break;
            case MotionEvent.ACTION_MOVE: {
                int i = e.findPointerIndex(activeFinger);
                if (fingerDown && i >= 0) tell(Proto.ACTION_MOVE, e.getX(i), e.getY(i));
                break;
            }
            case MotionEvent.ACTION_POINTER_UP:
                if (e.getPointerId(e.getActionIndex()) == activeFinger) lift();
                break;
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_CANCEL: lift(); break;
            default: break;
        }
        return true;
    }

    private float left() { return picture.getLeft() + picture.getWidth() / 2f * (1 - picture.getScaleX()) + picture.getTranslationX(); }
    private float top() { return picture.getTop() + picture.getHeight() / 2f * (1 - picture.getScaleY()) + picture.getTranslationY(); }

    private boolean inside(float x, float y) {
        float u = x - left(), v = y - top();
        return u >= 0 && v >= 0 && u < picture.getWidth() * picture.getScaleX() && v < picture.getHeight() * picture.getScaleY();
    }

    private void tell(int action, float x, float y) {
        lastX = x; lastY = y;
        int px = Math.round((x - left()) * 1000 / Math.max(1, picture.getWidth() * picture.getScaleX()));
        int py = Math.round((y - top()) * 1000 / Math.max(1, picture.getHeight() * picture.getScaleY()));
        if (touches != null) touches.touch(action, Math.max(0, Math.min(1000, px)), Math.max(0, Math.min(1000, py)));
        dot.at(x, y, action != Proto.ACTION_UP);
    }

    private void lift() {
        if (fingerDown) { fingerDown = false; tell(Proto.ACTION_UP, lastX, lastY); }
        activeFinger = -1;
    }

    /** A soft dot under the finger: the touch went out. */
    private static final class Dot extends View {
        private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        private float x, y;
        Dot(Context c) { super(c); p.setColor(Ui.ACCENT); setAlpha(0); }
        void at(float x, float y, boolean down) {
            this.x = x; this.y = y;
            animate().cancel();
            if (down) setAlpha(0.45f); else animate().alpha(0).setDuration(250).start();
            invalidate();
        }
        @Override protected void onDraw(Canvas c) { c.drawCircle(x, y, Ui.dp(getContext(), 18), p); }
    }

    // ---- picture ----

    void onConfig(byte[] c) { synchronized (lock) { config = c; stopDecoder(); startDecoder(); } }

    /** False if the decoder needs a whole picture before it can go on. */
    boolean onFrame(Proto.Frame f) {
        synchronized (lock) {
            if (decoder == null) return surface == null;         // not on the screen: nothing to ask for
            if (needWhole && !f.keyframe) { dropped++; return false; }
            try {
                show(0);
                int i = decoder.dequeueInputBuffer(50_000);
                if (i < 0) { needWhole = true; dropped++; return false; }    // a picture is missing now, the following ones build on it
                ByteBuffer b = decoder.getInputBuffer(i);
                b.clear();
                b.put(f.avc);
                decoder.queueInputBuffer(i, 0, f.avc.length, f.ptsUs, 0);
                needWhole = false;
                show(8_000);
                return true;
            } catch (RuntimeException e) {
                Log.w(TAG, "decoder: " + e);
                stopDecoder();
                startDecoder();
                return false;
            }
        }
    }

    /** Puts what is decoded on the screen; of several pictures only the newest. */
    private void show(long waitUs) {
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        int last = -1;
        while (true) {
            int i = decoder.dequeueOutputBuffer(info, last >= 0 ? 0 : waitUs);
            if (i >= 0) {
                if (last >= 0) decoder.releaseOutputBuffer(last, false);
                last = i;
            } else if (i == MediaCodec.INFO_TRY_AGAIN_LATER) break;
        }
        if (last >= 0) { decoder.releaseOutputBuffer(last, true); shown++; }
    }

    private void startDecoder() {
        if (surface == null || config == null || decoder != null) return;
        try {
            MediaFormat f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height);
            f.setByteBuffer("csd-0", ByteBuffer.wrap(config));
            f.setInteger(MediaFormat.KEY_PRIORITY, 0);
            f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 4 << 20);
            decoder = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
            if (decoder.getCodecInfo().getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
                    .isFeatureSupported(android.media.MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency)) f.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
            decoder.configure(f, surface, null, 0);
            decoder.start();
            needWhole = true;
        } catch (Exception e) {
            Log.e(TAG, "decoder", e);
            stopDecoder();
        }
    }

    void stopDecoder() {
        synchronized (lock) {
            MediaCodec d = decoder;
            decoder = null;
            needWhole = true;
            if (d != null) d.release();
        }
    }

    @Override public void surfaceCreated(SurfaceHolder h) { synchronized (lock) { surface = h.getSurface(); startDecoder(); } }
    @Override public void surfaceChanged(SurfaceHolder h, int f, int w, int hh) {}
    @Override public void surfaceDestroyed(SurfaceHolder h) { synchronized (lock) { stopDecoder(); surface = null; } }
}
