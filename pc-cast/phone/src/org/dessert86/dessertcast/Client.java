package org.dessert86.dessertcast;

import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;

import org.dessert86.pccast.FrameHeader;
import org.dessert86.pccast.Pairing;
import org.dessert86.pccast.Proto;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.ConnectException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.util.ArrayDeque;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/**
 * The phone's connection to a laptop: says hello with the code, then reads pictures and writes touches. Reading and writing have a
 * thread each (Android allows no network on the one that draws). If the line drops after it once worked, it tries again by itself.
 */
final class Client {
    private static final String TAG = "DessertCast";
    /** Steps the screen shows. After FAILED nothing more happens. */
    static final int CONNECTING = 0, NOT_CASTING = 1, WAIT_FOR_YES = 2, LIVE = 3, RECONNECTING = 4, FAILED = 5;

    interface Listener { void step(int step, String why); }

    private final Pairing to;
    private final CastView view;
    private final Listener listener;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final LinkedBlockingQueue<byte[]> queue = new LinkedBlockingQueue<>();
    private final ArrayDeque<Long> pings = new ArrayDeque<>();

    private volatile Socket socket;
    private volatile boolean closed;
    volatile int delayMs = -1;

    Client(Pairing to, CastView view, Listener listener) { this.to = to; this.view = view; this.listener = listener; }

    void start() { new Thread(this::run, "cast-read").start(); }

    private void run() {
        boolean once = false;
        long giveUp = SystemClock.elapsedRealtime() + 120_000;
        int drops = 0;
        while (!closed) {
            try {
                connect();
                once = true; drops = 0;
                post(LIVE, null);
                read();
            } catch (Refused e) {
                post(FAILED, e.getMessage());
                break;
            } catch (ConnectException e) {
                // The laptop answers "nobody listens here": PC Cast is not started, or a firewall or other address.
                if (!once && SystemClock.elapsedRealtime() < giveUp) post(NOT_CASTING, null);
                else if (!once) { post(FAILED, "Nothing answers at " + to.host + ":" + to.port + "."); break; }
                else if (++drops > 3) { post(FAILED, "The laptop stopped casting."); break; }
            } catch (Exception e) {
                Log.i(TAG, "line: " + e);
                if (closed) break;
                if (!once) { post(FAILED, "No answer from " + to.host + ". Are both in the same Wi-Fi?"); break; }
                if (++drops > 3) { post(FAILED, "The connection was lost."); break; }
                post(RECONNECTING, null);
            } finally {
                drop();
            }
            if (!closed) SystemClock.sleep(once ? 1500 : 2000);
        }
    }

    private static final class Refused extends IOException { Refused(String s) { super(s); } }

    private DataInputStream in;

    private void connect() throws IOException {
        Socket s = new Socket();
        socket = s;
        s.connect(new InetSocketAddress(to.host, to.port), 6000);
        s.setTcpNoDelay(true);
        s.setSoTimeout(40_000);                      // the person at the laptop has 30 seconds to say yes
        in = new DataInputStream(s.getInputStream());
        OutputStream out = s.getOutputStream();
        out.write(Proto.encodeHello(to.code, name()));
        byte[] r = new byte[5];
        while (true) {
            in.readFully(r);
            Proto.HelloReply a = Proto.decodeHelloReply(r);
            if (a.answer == Proto.REPLY_WRONG_CODE) throw new Refused("The code is not right. The laptop shows a new one each time casting ends.");
            if (a.answer == Proto.REPLY_REFUSED) throw new Refused("The laptop is connected to another phone.");
            if (a.answer == Proto.REPLY_OK) { view.setSource(a.width, a.height); break; }
            post(WAIT_FOR_YES, null);
        }
        s.setSoTimeout(10_000);
        queue.clear();
        synchronized (pings) { pings.clear(); }
        new Thread(() -> write(s, out), "cast-write").start();
    }

    static String name() {
        String maker = Build.MANUFACTURER == null ? "" : Build.MANUFACTURER, model = Build.MODEL == null ? "Phone" : Build.MODEL;
        return model.toLowerCase().startsWith(maker.toLowerCase()) || maker.equalsIgnoreCase("Google") ? model : maker + " " + model;
    }

    private void read() throws IOException {
        byte[] head = new byte[5];
        while (!closed) {
            in.readFully(head);
            FrameHeader h = Proto.decodeFrameHeader(head);
            byte[] p = new byte[h.len];
            in.readFully(p);
            if (h.type == Proto.TYPE_CONFIG) view.onConfig(p);
            else if (h.type == Proto.TYPE_FRAME) { if (!view.onFrame(Proto.decodeFramePayload(p))) askForWhole(); }
            else if (h.type == Proto.TYPE_PONG) {
                synchronized (pings) { Long at = pings.poll(); if (at != null) delayMs = (int) (SystemClock.elapsedRealtime() - at); }
            }
        }
    }

    private long asked;
    private void askForWhole() {
        long now = SystemClock.elapsedRealtime();
        if (now - asked < 500) return;
        asked = now;
        queue.add(new byte[] {Proto.TYPE_REFRESH});
    }

    private void write(Socket s, OutputStream out) {
        long next = 0;
        try {
            while (!closed && socket == s) {
                byte[] m = queue.poll(200, TimeUnit.MILLISECONDS);
                // Of moves that pile up only the last counts.
                while (m != null && isMove(m) && queue.peek() != null && isMove(queue.peek())) m = queue.poll();
                if (m != null) out.write(m);
                long now = SystemClock.elapsedRealtime();
                if (now >= next) {
                    next = now + 2000;
                    synchronized (pings) { pings.add(now); }
                    out.write(Proto.encodePing((int) now));
                }
            }
        } catch (Exception e) {
            try { s.close(); } catch (IOException ignored) {}       // the reading thread notices and tries again
        }
    }

    private static boolean isMove(byte[] m) { return m[0] == Proto.TYPE_TOUCH && m[1] == Proto.ACTION_MOVE; }

    void touch(int action, int x, int y) { if (!closed) queue.add(Proto.encodeTouch(action, 0, x, y)); }

    private void drop() {
        Socket s = socket;
        socket = null;
        try { if (s != null) s.close(); } catch (IOException ignored) {}
        view.stopDecoder();
    }

    void close() {
        closed = true;
        Socket s = socket;
        new Thread(() -> { try { if (s != null) s.close(); } catch (IOException ignored) {} }).start();
    }

    private void post(int step, String why) { main.post(() -> { if (!closed) listener.step(step, why); }); }
}
