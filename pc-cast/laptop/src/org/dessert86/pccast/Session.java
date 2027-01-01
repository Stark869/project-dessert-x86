package org.dessert86.pccast;

import android.content.Context;
import android.content.SharedPreferences;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.security.SecureRandom;
import java.util.Collections;

/** What the service does and the window shows: one cast at a time, so there is one of it. The window looks twice a second. */
final class Session {
    private Session() {}

    static final int IDLE = 0, WAITING = 1, LIVE = 2;

    static volatile int status = IDLE;
    /** Why the last cast ended or could not start, for the person in front of it; null if all is well. */
    static volatile String problem;

    static volatile int code = newCode();
    static volatile boolean touchOn = true;
    static volatile String phone = "";
    static volatile long since;
    static volatile int width, height, fps;
    static volatile long frames, bytes, touches;
    static volatile int lastX = -1, lastY = -1, lastAction;
    /** A second phone with the right code that waits for an answer; null if none does. */
    static volatile String asking;

    static final InjectClient inject = new InjectClient();

    // What can be chosen, kept between starts.
    static int port = Proto.DEFAULT_PORT, wantFps = 60, wantSize = 0;
    static boolean crosshair;

    static void load(Context c) {
        SharedPreferences p = prefs(c);
        port = p.getInt("port", Proto.DEFAULT_PORT);
        wantFps = p.getInt("fps", 60);
        wantSize = p.getInt("size", 0);
        crosshair = p.getBoolean("crosshair", false);
    }
    static void save(Context c) {
        prefs(c).edit().putInt("port", port).putInt("fps", wantFps).putInt("size", wantSize).putBoolean("crosshair", crosshair).apply();
    }
    private static SharedPreferences prefs(Context c) { return c.getSharedPreferences("cast", Context.MODE_PRIVATE); }

    static int newCode() { return 100000 + new SecureRandom().nextInt(900000); }

    static String spacedCode() { String s = Pairing.digits(code); return s.substring(0, 3) + " " + s.substring(3); }

    /** {interface, address} a phone in the same network can reach, or null. Wi-Fi and cable before anything else, no VPN. */
    static String[] lan() {
        String[] other = null;
        try {
            for (NetworkInterface n : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                String name = n.getName();
                if (!n.isUp() || n.isLoopback() || n.isPointToPoint() || name.startsWith("tun") || name.startsWith("dummy")) continue;
                for (InetAddress a : Collections.list(n.getInetAddresses())) {
                    if (!(a instanceof Inet4Address) || !a.isSiteLocalAddress()) continue;
                    String[] found = {name, a.getHostAddress()};
                    if (name.startsWith("wlan") || name.startsWith("eth")) return found;
                    if (other == null) other = found;
                }
            }
        } catch (Exception ignored) {}
        return other;
    }
}
