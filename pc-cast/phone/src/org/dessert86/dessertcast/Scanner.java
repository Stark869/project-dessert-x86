package org.dessert86.dessertcast;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.ImageFormat;
import android.graphics.Matrix;
import android.graphics.Outline;
import android.graphics.Paint;
import android.graphics.SurfaceTexture;
import android.hardware.camera2.CameraAccessException;
import android.hardware.camera2.CameraCaptureSession;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraDevice;
import android.hardware.camera2.CameraManager;
import android.hardware.camera2.CaptureRequest;
import android.media.Image;
import android.media.ImageReader;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.SystemClock;
import android.util.Log;
import android.util.Size;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.view.ViewOutlineProvider;
import android.widget.FrameLayout;

import org.dessert86.pccast.Pairing;
import org.dessert86.pccast.QrReader;
import org.dessert86.pccast.ui.Ui;

import java.nio.ByteBuffer;
import java.util.Arrays;

/** A square camera window that looks for a laptop's QR code. Pictures stay in memory and are gone when it closes. */
final class Scanner extends FrameLayout implements TextureView.SurfaceTextureListener {
    interface Found { void found(Pairing p); void failed(String why); }

    private final TextureView preview;
    private final Found listener;
    private HandlerThread thread;
    private Handler work;
    private CameraDevice camera;
    private CameraCaptureSession session;
    private CaptureRequest.Builder request;
    private ImageReader reader;
    private Size size;
    private boolean torch;
    private volatile boolean done;
    private long hint;

    Scanner(Context c, Found f) {
        super(c);
        listener = f;
        setBackgroundColor(0xFF000000);
        setOutlineProvider(new ViewOutlineProvider() {
            @Override public void getOutline(View v, Outline o) { o.setRoundRect(0, 0, v.getWidth(), v.getHeight(), Ui.dp(c, 24)); }
        });
        setClipToOutline(true);
        preview = new TextureView(c);
        preview.setSurfaceTextureListener(this);
        addView(preview, new LayoutParams(-1, -1));
        addView(new Frame(c), new LayoutParams(-1, -1));
    }

    static boolean hasCamera(Context c) { return c.getPackageManager().hasSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY); }

    @Override protected void onMeasure(int w, int h) { super.onMeasure(w, MeasureSpec.makeMeasureSpec(MeasureSpec.getSize(w), MeasureSpec.EXACTLY)); }

    /** The frame to hold the code in, with a line that wanders through it. */
    private static final class Frame extends View {
        private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        Frame(Context c) { super(c); p.setColor(Ui.ACCENT); }
        @Override protected void onDraw(Canvas c) {
            float w = getWidth(), a = w * 0.17f, b = w - a, r = Ui.dp(getContext(), 18);
            p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(Ui.dp(getContext(), 3)); p.setAlpha(255);
            c.drawRoundRect(a, a, b, b, r, r, p);
            float t = (SystemClock.uptimeMillis() % 2400) / 2400f, y = a + r + (b - a - 2 * r) * (t < 0.5f ? 2 * t : 2 - 2 * t);
            p.setStyle(Paint.Style.FILL); p.setAlpha(170);
            c.drawRect(a + r / 2, y, b - r / 2, y + Ui.dp(getContext(), 2), p);
            postInvalidateOnAnimation();
        }
    }

    @Override public void onSurfaceTextureAvailable(SurfaceTexture t, int w, int h) { open(t, w, h); }
    @Override public void onSurfaceTextureSizeChanged(SurfaceTexture t, int w, int h) { fit(w, h); }
    @Override public void onSurfaceTextureUpdated(SurfaceTexture t) {}
    @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture t) { close(); return true; }

    private void open(SurfaceTexture texture, int w, int h) {
        CameraManager m = getContext().getSystemService(CameraManager.class);
        try {
            String use = null;
            for (String id : m.getCameraIdList()) {
                Integer side = m.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING);
                if (use == null || side != null && side == CameraCharacteristics.LENS_FACING_BACK) use = id;
                if (side != null && side == CameraCharacteristics.LENS_FACING_BACK) break;
            }
            if (use == null) { fail("This device has no camera."); return; }
            CameraCharacteristics cc = m.getCameraCharacteristics(use);
            size = choose(cc.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP).getOutputSizes(ImageFormat.YUV_420_888));
            texture.setDefaultBufferSize(size.getWidth(), size.getHeight());
            fit(w, h);
            thread = new HandlerThread("cast-scan");
            thread.start();
            work = new Handler(thread.getLooper());
            reader = ImageReader.newInstance(size.getWidth(), size.getHeight(), ImageFormat.YUV_420_888, 2);
            reader.setOnImageAvailableListener(this::look, work);
            Surface show = new Surface(texture);
            m.openCamera(use, new CameraDevice.StateCallback() {
                @Override public void onOpened(CameraDevice d) { camera = d; if (done) { d.close(); return; } begin(d, show, cc); }
                @Override public void onDisconnected(CameraDevice d) { d.close(); fail("The camera is used by another app."); }
                @Override public void onError(CameraDevice d, int error) { d.close(); fail("The camera did not start (" + error + ")."); }
            }, work);
        } catch (CameraAccessException | SecurityException | NullPointerException e) {
            Log.w("DessertCast", "camera", e);
            fail("The camera did not start.");
        }
    }

    /** About 1280 by 720: enough for a code that fills a third of the picture, and quick to search. */
    private static Size choose(Size[] all) {
        Size best = all[0];
        for (Size s : all) if (Math.abs(s.getWidth() * s.getHeight() - 921600) < Math.abs(best.getWidth() * best.getHeight() - 921600)) best = s;
        return best;
    }

    /** The camera's picture fills the square and is cut, not squeezed. The phone is held upright here (MainActivity sees to that). */
    private void fit(int w, int h) {
        if (size == null || w == 0 || h == 0) return;
        float picture = (float) size.getHeight() / size.getWidth(), window = (float) w / h;
        Matrix m = new Matrix();
        if (picture < window) m.setScale(1, window / picture, w / 2f, h / 2f); else m.setScale(picture / window, 1, w / 2f, h / 2f);
        preview.setTransform(m);
    }

    private void begin(CameraDevice d, Surface show, CameraCharacteristics cc) {
        try {
            request = d.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW);
            request.addTarget(show);
            request.addTarget(reader.getSurface());
            int[] focus = cc.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES);
            if (focus != null) for (int f : focus) if (f == CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE) request.set(CaptureRequest.CONTROL_AF_MODE, f);
            d.createCaptureSession(Arrays.asList(show, reader.getSurface()), new CameraCaptureSession.StateCallback() {
                @Override public void onConfigured(CameraCaptureSession s) { session = s; go(); }
                @Override public void onConfigureFailed(CameraCaptureSession s) { fail("The camera did not start."); }
            }, work);
        } catch (CameraAccessException | IllegalStateException e) { fail("The camera did not start."); }
    }

    private void go() {
        if (done) return;
        try {
            request.set(CaptureRequest.FLASH_MODE, torch ? CaptureRequest.FLASH_MODE_TORCH : CaptureRequest.FLASH_MODE_OFF);
            session.setRepeatingRequest(request.build(), null, work);
        } catch (CameraAccessException | IllegalStateException e) { Log.w("DessertCast", "camera", e); }
    }

    boolean toggleTorch() { torch = !torch; if (work != null && session != null) work.post(this::go); return torch; }

    private void look(ImageReader r) {
        try (Image i = r.acquireLatestImage()) {
            if (i == null || done) return;
            Image.Plane p = i.getPlanes()[0];
            ByteBuffer b = p.getBuffer();
            byte[] grey = new byte[p.getRowStride() * i.getHeight()];
            b.get(grey, 0, Math.min(grey.length, b.remaining()));
            String s = QrReader.read(grey, i.getWidth(), i.getHeight(), p.getRowStride());
            if (s == null) return;
            Pairing found = Pairing.parseLink(s);
            if (found != null) { done = true; post(() -> listener.found(found)); }
            else if (SystemClock.elapsedRealtime() - hint > 4000) { hint = SystemClock.elapsedRealtime(); post(() -> listener.failed(null)); }
        } catch (IllegalStateException ignored) {}
    }

    private void fail(String why) { if (!done) { done = true; post(() -> listener.failed(why)); } }

    void close() {
        done = true;
        CameraDevice d = camera;
        camera = null;
        if (d != null) try { d.close(); } catch (RuntimeException ignored) {}
        if (reader != null) { reader.close(); reader = null; }
        if (thread != null) { thread.quitSafely(); thread = null; }
    }
}
