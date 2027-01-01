# PC Cast: the laptop's screen on a phone

Two apps, both ours: **PC Cast** on the laptop (part of the system, `pc-cast/laptop`) and **Dessert Cast** on the phone (`pc-cast/phone`, an ordinary
app without root, Android 11 or newer). A beta: it has run in a virtual computer, not yet on a real laptop and phone.

## Use it

You need update 202701011353 or newer on the laptop, and a phone with Android 11 or newer. PC Cast and Dessert Cast 2.0 belong together: older
versions of either one do not work with them.

(The pictures are screenshots from the virtual computer; the phones around them are drawn.)

**1. Turn it on.** Dessert Toolbox > Settings > Display > **Cast this screen to a phone**. Press **Apply** and restart. PC Cast is then among the apps.

![The switch in Dessert Toolbox](pc-cast/1-turn-on.png)

**2. Install Dessert Cast on the phone.** `DessertCast-2.0.apk` is in #changelogs on our Discord. Android may ask whether the app you open it from may
install apps: allow it. Connect the phone to the same Wi-Fi as the laptop.

![Dessert Cast on the phone](pc-cast/2-phone-app.png)

**3. Open PC Cast on the laptop** and press **Start casting**.

![Start casting](pc-cast/3-start.png)

**4. Choose the screen, then press Share.**

![Choose the screen, then Share](pc-cast/4-share.png)

**5. Press Scan QR code on the phone** and point it at the laptop. Or type the six digits and the address below them.

![Scan the code](pc-cast/5-scan.png)

**6. Done.** Tap the picture to tap the laptop.

![The laptop's screen on the phone](pc-cast/6-phone.png)

The thin line at the top brings back the buttons. **Touch / Zoom**: in Zoom, your fingers move the picture and not the laptop. The others turn the
picture, show the numbers and disconnect. In PC Cast, **Remote touch** stops the phone from controlling the laptop while it still watches, and
**Stop casting** ends it.

### If it does not work

| You see | What it means |
| --- | --- |
| Press Start casting in PC Cast | The laptop answers, but casting is not on. The phone connects by itself once it is |
| No answer from … | Different networks, or a Wi-Fi that keeps its devices apart (guest networks do) |
| The code is not right | PC Cast makes a new code each time casting ends, with Refresh, and after ten wrong ones |
| View only | The input helper does not run. Restart the laptop; the reason is in `logs/boot-N/pccast.txt` |

## How it works

- One TCP connection (port 7337, can be changed). Down: H.264 from Android's own encoder. Up: touches in thousandths of the picture's width and
  height, so sizes on both sides do not matter. All messages: `Proto.java`.
- Touches go to a small root program (`pc-cast/helper`), which is a touchscreen to the kernel. It accepts a position and nothing else.
- A phone needs the code. A second phone gets in only if someone at the laptop says so. **The connection is not encrypted**: whoever can record the
  network's traffic can see the picture. Use it at home, not in a café.
- No sound yet; one finger at a time.
- The QR code is written and read by our own code (`QrEncoder.java`, `QrReader.java`); the phone's camera picture never leaves the app.

## Build and test

    sh pc-cast/build.sh --test-key      both apps into build/pc-cast
    sh tools/test_pccast_core.sh        messages, positions, QR code; plain Java, a few seconds
    tools/qemu_pccast_test.py TREE      both apps in one virtual Android: pairing, picture, touch, a wrong code
