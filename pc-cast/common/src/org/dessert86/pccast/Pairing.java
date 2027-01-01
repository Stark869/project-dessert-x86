package org.dessert86.pccast;

/** What the phone needs to reach a laptop: its address, port and the session's code. In the QR code: dessertcast://192.168.1.42:7337?c=482917 */
public final class Pairing {
    public static final String SCHEME = "dessertcast";

    public final String host;
    public final int port;
    /** Six digits, or -1 if only the address is known. */
    public final int code;

    public Pairing(String host, int port, int code) { this.host = host; this.port = port; this.code = code; }

    public String link() { return SCHEME + "://" + host + ":" + port + "?c=" + digits(code); }

    public static String digits(int code) { return String.format(java.util.Locale.ROOT, "%06d", code); }

    /** Reads a scanned link; null for anything else. */
    public static Pairing parseLink(String s) {
        String start = SCHEME + "://";
        if (s == null || !s.startsWith(start)) return null;
        int q = s.indexOf("?c=");
        if (q < 0) return null;
        int code = parseCode(s.substring(q + 3));
        String address = s.substring(start.length(), q);
        if (address.endsWith("/")) address = address.substring(0, address.length() - 1);
        Pairing p = parseAddress(address);
        return p == null || code < 0 ? null : new Pairing(p.host, p.port, code);
    }

    /** "192.168.1.42" or "192.168.1.42:7337" (also a host name); null if it is neither. */
    public static Pairing parseAddress(String s) {
        if (s == null) return null;
        s = s.trim();
        int port = Proto.DEFAULT_PORT, colon = s.indexOf(':');
        if (colon >= 0) {
            port = number(s.substring(colon + 1), 5);
            if (!validPort(port)) return null;
            s = s.substring(0, colon);
        }
        if (!s.matches("[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?")) return null;
        if (s.matches("[0-9.]+")) {            // an address, so it has to be a whole one
            String[] parts = s.split("\\.", -1);
            if (parts.length != 4) return null;
            for (String p : parts) { int v = number(p, 3); if (v < 0 || v > 255) return null; }
        }
        return new Pairing(s, port, -1);
    }

    public static int parseCode(String s) {
        s = s.replace(" ", "");
        return s.length() == 6 ? number(s, 6) : -1;
    }

    /** Ports an app may use; the ones below 1024 belong to the system. */
    public static boolean validPort(int port) { return port >= 1024 && port <= 65535; }

    /** A plain decimal number of at most `most` digits, or -1. */
    public static int number(String s, int most) {
        if (s.isEmpty() || s.length() > most) return -1;
        int v = 0;
        for (char c : s.toCharArray()) { if (c < '0' || c > '9') return -1; v = v * 10 + c - '0'; }
        return v;
    }
}
