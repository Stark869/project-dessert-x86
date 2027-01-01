# PC Cast: the laptop's screen on a phone

Two apps, both ours: **PC Cast** on the laptop (part of the system, `pc-cast/laptop`) and **Dessert Cast** on the phone (`pc-cast/phone`, an ordinary
app without root, Android 11 or newer). A beta: it has run in a virtual computer, not yet on a real laptop and phone.

## Use it

1. Dessert Toolbox, Settings, "Cast this screen to a phone", then restart. PC Cast appears among the apps.
2. Install Dessert Cast on the phone. Both must be in the same Wi-Fi.
3. PC Cast: **Start casting**, and allow recording the screen.
4. Dessert Cast: **Scan QR code**, or type the six digits and the address below them.

On the phone, touch the picture to touch the laptop. The thin line at the top brings back the toolbar: **Touch / Zoom** (in Zoom, fingers move the
picture and not the laptop), turn, numbers, disconnect. In PC Cast, *Remote touch* stops the phone from controlling the laptop while it still watches.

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
