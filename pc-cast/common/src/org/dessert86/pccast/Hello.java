package org.dessert86.pccast;

/** The phone's opening message: protocol version, the 6-digit session code and the phone's name. */
public final class Hello {
    public final int version;
    public final int code;
    public final String name;
    public Hello(int version, int code, String name) { this.version = version; this.code = code; this.name = name; }
}
