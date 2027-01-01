package org.dessert86.pccast;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.MediaCodec;
import android.media.MediaCodecInfo;
import android.media.MediaFormat;
import android.media.projection.MediaProjection;
import android.media.projection.MediaProjectionManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.util.DisplayMetrics;
import android.util.Log;
import android.view.Display;
import android.view.Surface;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.BindException;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.util.Arrays;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * Foreground service: captures the screen (MediaProjection, VirtualDisplay, H.264 encoder), serves it to one phone over TCP and hands
 * the phone's touches to the root input helper (InjectClient). A phone has to know the session's code; after ten wrong ones the code
 * changes. A second phone gets in only if the person at the laptop says so. Messages: Proto.
 */
public class CastService extends Service {
    private static final String TAG = "PCCast";
    static final String EXTRA_RESULT_CODE = "resultCode", EXTRA_RESULT_DATA = "resultData";
    static final String STOP = "stop", TOUCH = "touch", COPY = "copy";
    private static final String CHANNEL = "pccast";
    private static final int NOTE = 1;

    private static volatile CastService self;

    private MediaProjection projection;
    private VirtualDisplay virtualDisplay;
    private MediaCodec encoder;
    private Surface inputSurface;
    private ServerSocket server;
    private Thread drain;
    private PowerManager.WakeLock awake;
    private volatile boolean stopped;
    private int wrongCodes;

    /** The phone that gets the picture. Its output is used by one thread at a time, guarded by `lock`. */
    private final Object lock = new Object();
    private volatile Socket client;
    private OutputStream out;
    private byte[] config;
    private boolean waitForWhole;              // after a new start the phone can do nothing with a picture that refers to older ones
    private boolean fingerDown;

    private CountDownLatch answer;
    private volatile boolean letIn;

    @Override public IBinder onBind(Intent i) { return null; }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? null : intent.getAction();
        if (self == this && !stopped) {
            if (STOP.equals(action)) stopSelf();
            else if (TOUCH.equals(action)) setTouch(!Session.touchOn);
            else if (COPY.equals(action)) copyCode(this);
            return START_NOT_STICKY;
        }
        if (intent == null || !intent.hasExtra(EXTRA_RESULT_DATA)) { stopSelf(); return START_NOT_STICKY; }
        self = this;
        Session.load(this);
        Session.problem = null;
        Session.touchOn = true;
        Session.status = Session.WAITING;
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "PC Cast", NotificationManager.IMPORTANCE_LOW));
        try {
            startForeground(NOTE, notice(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
            MediaProjectionManager m = getSystemService(MediaProjectionManager.class);
            projection = m.getMediaProjection(intent.getIntExtra(EXTRA_RESULT_CODE, 0), intent.getParcelableExtra(EXTRA_RESULT_DATA));
            projection.registerCallback(new MediaProjection.Callback() {
                @Override public void onStop() { stopSelf(); }
            }, new Handler(Looper.getMainLooper()));
            startEncoder();
            server = new ServerSocket(Session.port);
        } catch (BindException e) {
            return fail("Port " + Session.port + " is in use. Choose another one in the settings.", e);
        } catch (Exception e) {
            return fail("The screen could not be captured (" + e.getMessage() + ").", e);
        }
        awake = getSystemService(PowerManager.class).newWakeLock(PowerManager.SCREEN_DIM_WAKE_LOCK, "pccast:live");
        new Thread(this::serve, "pccast-server").start();
        drain = new Thread(this::drainLoop, "pccast-drain");
        drain.start();
        return START_NOT_STICKY;
    }

    private int fail(String why, Exception e) {
        Log.e(TAG, why, e);
        Session.problem = why;
        stopSelf();
        return START_NOT_STICKY;
    }

    // ---- picture ----

    private void startEncoder() throws IOException {
        DisplayMetrics dm = new DisplayMetrics();
        getSystemService(DisplayManager.class).getDisplay(Display.DEFAULT_DISPLAY).getRealMetrics(dm);
        encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
        MediaCodecInfo.CodecCapabilities caps = encoder.getCodecInfo().getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC);
        int[] s = pick(caps.getVideoCapabilities(), dm.widthPixels, dm.heightPixels, encoder.getCodecInfo().isHardwareAccelerated());
        MediaFormat f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, s[0], s[1]);
        f.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface);
        int rate = (int) Math.max(1_500_000, Math.min(20_000_000, (long) s[0] * s[1] * s[2] * 7 / 100));
        f.setInteger(MediaFormat.KEY_BIT_RATE, caps.getVideoCapabilities().getBitrateRange().clamp(rate));
        f.setInteger(MediaFormat.KEY_FRAME_RATE, s[2]);
        f.setFloat(MediaFormat.KEY_MAX_FPS_TO_ENCODER, s[2]);
        f.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 5);           // a phone asks for a whole picture when it needs one
        f.setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 200_000);
        f.setInteger(MediaFormat.KEY_PRIORITY, 0);
        f.setInteger(MediaFormat.KEY_LATENCY, 1);
        f.setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0);
        encoder.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE);
        inputSurface = encoder.createInputSurface();
        encoder.start();
        virtualDisplay = projection.createVirtualDisplay("PC Cast", s[0], s[1], dm.densityDpi, DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, inputSurface, null, null);
        Session.width = s[0]; Session.height = s[1]; Session.fps = s[2];
        Log.i(TAG, encoder.getName() + " " + s[0] + "x" + s[1] + " " + s[2] + " fps");
    }

    /**
     * Width, height and pictures a second the encoder can do. What was chosen comes first, then half the pictures, then smaller sizes.
     * "Auto" is at most 1200 lines, and 720 at 30 when the processor has to do the work alone.
     */
    private static int[] pick(MediaCodecInfo.VideoCapabilities v, int w, int h, boolean hardware) {
        int own = Math.min(w, h), want = Session.wantSize;
        int top = Math.min(own, want > 0 ? want : hardware ? 1200 : 720), fps = want == 0 && !hardware ? 30 : Session.wantFps;
        int across = Math.max(2, v.getWidthAlignment()), down = Math.max(2, v.getHeightAlignment());
        for (int lines : new int[] {top, 1080, 900, 720, 540, 480}) {
            if (lines > top) continue;
            int a = Math.round((float) w * lines / own / across) * across, b = Math.round((float) h * lines / own / down) * down;
            for (int f : new int[] {fps, 30}) if (v.areSizeAndRateSupported(a, b, f)) return new int[] {a, b, f};
        }
        return new int[] {640, 360, 30};
    }

    private void drainLoop() {
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        try {
            while (!stopped) {
                int i = encoder.dequeueOutputBuffer(info, 50_000);
                if (i < 0) continue;
                ByteBuffer b = encoder.getOutputBuffer(i);
                byte[] data = new byte[info.size];
                if (b != null) { b.position(info.offset); b.get(data); }
                encoder.releaseOutputBuffer(i, false);
                if (info.size == 0) continue;
                synchronized (lock) {
                    if ((info.flags & MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                        config = data;
                        send(Proto.TYPE_CONFIG, data);
                        continue;
                    }
                    boolean whole = (info.flags & MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0;
                    if (out == null || waitForWhole && !whole) continue;
                    waitForWhole = false;
                    send(Proto.TYPE_FRAME, Proto.encodeFramePayload(info.presentationTimeUs, whole, data));
                    Session.frames++;
                }
            }
        } catch (IllegalStateException e) {
            if (!stopped) { fail("The video encoder stopped.", e); }
        }
    }

    /** Call with `lock` held. A phone that is gone is dropped here; its reading thread does the rest. */
    private void send(int type, byte[] payload) {
        if (out == null) return;
        try {
            byte[] head = Proto.encodeFrameHeader(type, payload.length), all = Arrays.copyOf(head, head.length + payload.length);
            System.arraycopy(payload, 0, all, head.length, payload.length);
            out.write(all);
            Session.bytes += all.length;
        } catch (IOException e) {
            out = null;
            close(client);
        }
    }

    private void wholePicture() {
        Bundle b = new Bundle();
        b.putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0);
        try { encoder.setParameters(b); } catch (IllegalStateException ignored) {}
    }

    // ---- phones ----

    private void serve() {
        while (!stopped) {
            try {
                Socket s = server.accept();
                new Thread(() -> talk(s), "pccast-phone").start();
            } catch (IOException e) {
                if (!stopped) fail("The connection was closed by the system.", e);
                return;
            }
        }
    }

    private void talk(Socket s) {
        try {
            s.setTcpNoDelay(true);
            s.setSoTimeout(8000);
            s.setSendBufferSize(256 << 10);          // little waits in line, so the picture stays close to now
            DataInputStream in = new DataInputStream(s.getInputStream());
            byte[] hello = new byte[Proto.HELLO_HEAD];
            in.readFully(hello);
            hello = Arrays.copyOf(hello, Proto.helloLength(hello));
            in.readFully(hello, Proto.HELLO_HEAD, hello.length - Proto.HELLO_HEAD);
            Hello h = Proto.decodeHello(hello);
            if (!codeIsRight(h.code)) { reply(s, Proto.REPLY_WRONG_CODE); return; }
            String name = h.name.isEmpty() ? "Phone" : h.name;
            Socket before = client;
            if (before != null && !(name.equals(Session.phone) && before.getInetAddress().equals(s.getInetAddress()))) {
                reply(s, Proto.REPLY_WAIT);
                if (!ask(name)) { reply(s, Proto.REPLY_REFUSED); return; }
            }
            synchronized (this) {
                close(client);
                synchronized (lock) {
                    if (stopped) return;
                    client = s;
                    reply(s, Proto.REPLY_OK);
                    out = s.getOutputStream();
                    waitForWhole = true;
                    Session.frames = Session.bytes = Session.touches = 0;
                    Session.lastX = -1;
                    Session.phone = name;
                    Session.since = android.os.SystemClock.elapsedRealtime();
                    Session.status = Session.LIVE;
                    if (config != null) send(Proto.TYPE_CONFIG, config);
                }
            }
            if (!awake.isHeld()) awake.acquire();
            wholePicture();
            refreshNotice();
            s.setSoTimeout(15000);                   // the phone pings every two seconds
            listen(in);
        } catch (Exception e) {
            Log.i(TAG, "phone gone: " + e);
        } finally {
            close(s);
            boolean last = false;
            synchronized (lock) {
                if (client == s) { client = null; out = null; last = true; }
            }
            if (last) {
                liftFinger();
                if (awake.isHeld()) awake.release();
                if (!stopped) { Session.status = Session.WAITING; refreshNotice(); }
            }
        }
    }

    private void listen(DataInputStream in) throws IOException {
        while (!stopped) {
            int type = in.readUnsignedByte(), rest = Proto.upstreamRest(type);
            if (rest < 0) throw new IOException("unknown message " + type);
            byte[] m = new byte[rest + 1];
            m[0] = (byte) type;
            in.readFully(m, 1, rest);
            if (type == Proto.TYPE_TOUCH) touch(Proto.decodeTouch(m));
            else if (type == Proto.TYPE_REFRESH) wholePicture();
            else if (type == Proto.TYPE_PING) synchronized (lock) { send(Proto.TYPE_PONG, Arrays.copyOfRange(m, 1, 5)); }
        }
    }

    private synchronized boolean codeIsRight(int code) throws InterruptedException {
        if (code == Session.code) { wrongCodes = 0; return true; }
        Thread.sleep(400);
        if (++wrongCodes >= 10) { Session.code = Session.newCode(); wrongCodes = 0; }
        return false;
    }

    private static void reply(Socket s, int answer) throws IOException {
        s.getOutputStream().write(Proto.encodeHelloReply(answer, Session.width, Session.height));
    }

    /** Asks the person at the laptop whether this phone may take over; no answer in 30 seconds is a no. */
    private boolean ask(String name) throws InterruptedException {
        CountDownLatch l;
        synchronized (this) {
            if (answer != null) return false;
            letIn = false;
            l = answer = new CountDownLatch(1);
        }
        Session.asking = name;
        refreshNotice();
        try { l.await(30, TimeUnit.SECONDS); return letIn && !stopped; }
        finally { Session.asking = null; synchronized (this) { answer = null; } }
    }

    static void answerPhone(boolean yes) {
        CastService s = self;
        if (s == null) return;
        synchronized (s) { if (s.answer != null) { s.letIn = yes; s.answer.countDown(); } }
    }

    static void disconnectPhone() { CastService s = self; if (s != null) close(s.client); }

    // ---- touches ----

    private synchronized void touch(Touch t) {
        Session.lastX = t.xPerMille; Session.lastY = t.yPerMille; Session.lastAction = t.action;
        Session.touches++;
        if (!Session.touchOn) return;
        if (t.action == Proto.ACTION_MOVE && !fingerDown) return;
        Session.inject.send(t);
        fingerDown = t.action != Proto.ACTION_UP;
    }

    private synchronized void liftFinger() {
        if (fingerDown) Session.inject.send(new Touch(Proto.ACTION_UP, 0, 0, 0));
        fingerDown = false;
    }

    static void setTouch(boolean on) {
        Session.touchOn = on;
        CastService s = self;
        if (s != null) { if (!on) new Thread(s::liftFinger).start(); s.refreshNotice(); }
    }

    // ---- notification ----

    private PendingIntent order(String action) {
        return PendingIntent.getService(this, 0, new Intent(this, CastService.class).setAction(action), PendingIntent.FLAG_IMMUTABLE);
    }

    private Notification.Action button(String text, String action) { return new Notification.Action.Builder(null, text, order(action)).build(); }

    private Notification notice() {
        String asking = Session.asking;
        boolean live = Session.status == Session.LIVE;
        PendingIntent open = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_cast).setOngoing(true).setContentIntent(open)
                .setContentTitle(asking != null ? asking + " wants to connect" : live ? "Casting to " + Session.phone : "Waiting for your phone")
                .setContentText(asking != null ? "Open PC Cast to answer" : "Code " + Session.spacedCode() + (Session.touchOn ? "" : " · touch is off"))
                .addAction(button(Session.touchOn ? "Pause touch" : "Allow touch", TOUCH)).addAction(button("Copy code", COPY)).addAction(button("Stop", STOP)).build();
    }

    private void refreshNotice() { if (!stopped) getSystemService(NotificationManager.class).notify(NOTE, notice()); }

    static void copyCode(Context c) {
        c.getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("PC Cast code", Pairing.digits(Session.code)));
    }

    // ---- the end ----

    private static void close(java.io.Closeable c) { try { if (c != null) c.close(); } catch (IOException ignored) {} }

    @Override public void onDestroy() {
        if (self == this) {
            stopped = true;
            self = null;
            synchronized (this) { if (answer != null) answer.countDown(); }
            close(server);
            close(client);
            try { if (drain != null) drain.join(1000); } catch (InterruptedException ignored) {}
            if (virtualDisplay != null) virtualDisplay.release();
            try { if (encoder != null) encoder.release(); } catch (IllegalStateException ignored) {}
            if (inputSurface != null) inputSurface.release();
            if (projection != null) projection.stop();
            new Thread(() -> { liftFinger(); Session.inject.close(); }).start();
            Session.status = Session.IDLE;
            Session.code = Session.newCode();        // the old code is of no use to anyone who saw it
            stopForeground(STOP_FOREGROUND_REMOVE);
        }
        super.onDestroy();
    }
}
