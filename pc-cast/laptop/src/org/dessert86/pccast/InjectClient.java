package org.dessert86.pccast;

import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.util.Log;

import java.io.OutputStream;

/**
 * Sends touches to the root uinput helper over its unix socket. The helper (pc-cast/helper/uinput_helper.c) binds the
 * filesystem path /dev/socket/pccast, or the abstract name "pccast" as a fallback; we try the filesystem path first.
 * Each opcode is one 6-byte SEQPACKET datagram (Proto.encodeInject). The phone's per-mille coordinates are scaled to
 * the helper's 0..32767 absolute range here (Coord.toAbs).
 */
public final class InjectClient {
    private static final String TAG = "PCCast";

    private LocalSocket socket;
    private OutputStream out;

    private synchronized boolean ensureConnected() {
        if (out != null) return true;
        LocalSocket s = new LocalSocket(LocalSocket.SOCKET_SEQPACKET);
        try {
            s.connect(new LocalSocketAddress("/dev/socket/pccast", LocalSocketAddress.Namespace.FILESYSTEM));
        } catch (Exception e1) {
            try {
                s = new LocalSocket(LocalSocket.SOCKET_SEQPACKET);
                s.connect(new LocalSocketAddress("pccast", LocalSocketAddress.Namespace.ABSTRACT));
            } catch (Exception e2) {
                Log.w(TAG, "uinput helper not reachable: " + e2);
                return false;
            }
        }
        try {
            socket = s;
            out = s.getOutputStream();
            return true;
        } catch (Exception e) {
            close();
            return false;
        }
    }

    /** Whether the helper answers. Takes its only place, so close() afterwards unless a cast is running. */
    public synchronized boolean ready() { return ensureConnected(); }

    /** Scale and forward one touch to the helper. Drops the event (and resets the link) on any I/O error. */
    public synchronized void send(Touch t) {
        if (!ensureConnected()) return;
        byte[] op = Proto.encodeInject(t.action, Coord.toAbs(t.xPerMille), Coord.toAbs(t.yPerMille));
        try {
            out.write(op);
            out.flush();
        } catch (Exception e) {
            Log.w(TAG, "inject write failed: " + e);
            close();
        }
    }

    public synchronized void close() {
        try { if (socket != null) socket.close(); } catch (Exception ignored) {}
        socket = null;
        out = null;
    }
}
