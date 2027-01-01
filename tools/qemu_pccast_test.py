#!/usr/bin/env python3
"""Both cast apps (pc-cast/) in one whole system in QEMU: PC Cast casts the screen and Dessert Cast, installed beside it, watches.
  tools/qemu_pccast_test.py DESSERT_TREE [IMAGE]    DESSERT_TREE: a dessert folder (hard links are fine); IMAGE: a disk this test made before
Before: sh pc-cast/build.sh --test-key; sh pc-cast/helper/build.sh. Needs what tools/qemu_encryption_test.py needs. DESSERT_TEST_CFG='SELINUX_ENFORCE=1' tests with
SELinux blocking. HOLD=1 leaves it running at the end. Pictures in build/qemu-pccast. What it cannot show: a camera, Wi-Fi, hardware
video, the delay. Prints PCCAST_QEMU_TEST_PASS."""
import base64, os, re, shutil, struct, subprocess, sys, time, zlib
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q
import qemu_encryption_test as t
import qemu_icons_test as icons_test
import qemu_toolbox_test as tb

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PC, PHONE = 'org.dessert86.pccast', 'org.dessert86.dessertcast'
check = tb.check


def shot(g, name):
    """A picture with the right colours (QEMU's has red and blue the wrong way round here)."""
    f = os.path.join(q.W, name + '.png')
    q.screendump(f)
    head, wh, top, px = open(os.path.join(q.W, 'screen.ppm'), 'rb').read().split(b'\n', 3)
    w, h = map(int, wh.split())
    px = bytearray(px[:w * h * 3])
    px[0::3], px[2::3] = px[2::3], px[0::3]
    part = lambda t, b: struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b))
    rows = b''.join(b'\0' + bytes(px[y * w * 3:(y + 1) * w * 3]) for y in range(h))
    with open(f, 'wb') as o:
        o.write(b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + part(b'IDAT', zlib.compress(rows)) + part(b'IEND', b''))


def nodes(g, app):
    tb.APP = app
    return tb.nodes(g)


def until(g, app, text, limit=30):
    end = time.time() + limit
    while True:
        ns = nodes(g, app)
        n = tb.find(ns, text)
        if n or time.time() > end:
            return n


def texts(ns):
    return [n[0] for n in ns if n[0]]


def down_to(g, app, text):
    for _ in range(5):
        ns = nodes(g, app)
        n = next((x for x in ns if x[0].strip('\xa0 ') == text), None)     # (the button, not a sentence with its name)
        if n:
            return n
        g.sh('input swipe %d %d %d %d 300' % (W // 2, H * 3 // 4, W // 2, H // 3))
        time.sleep(1)


def steps(g):
    global W, H
    W, H = map(int, re.findall(r'(\d+)x(\d+)', g.sh('wm size'))[-1])
    # an address of its own: this computer has no network
    # (Android clears the address of a new eth interface, so it gets it once Android has seen it)
    g.sh('ip link add eth9 type dummy; ip link set eth9 up; sleep 8; ip addr add 192.168.77.1/24 dev eth9')
    check('PC Cast was installed at the start', g.wait('pm path --user 10 ' + PC, 'package:', 120), g.sh('cat /postinstall/dessert/logs/boot-*/pccast.txt'))
    check('the input helper runs', g.sh('pidof pc-cast-uinput-helper'), g.sh('cat /postinstall/dessert/logs/boot-*/pccast.txt'))
    dev = g.sh('dumpsys input | grep -A 40 "PC Cast virtual pointer"')
    check('Android takes it for a touchscreen', re.search(r'Sources:.*TOUCHSCREEN', dev), dev)
    print('  SELinux: ' + g.sh('getenforce'), flush=True)
    b = base64.b64encode(open(os.path.join(ROOT, 'build/pc-cast/test_client'), 'rb').read()).decode()
    g.sh('rm -f /data/local/tmp/c.b64')
    for i in range(0, len(b), 3000):
        g.sh('echo %s >> /data/local/tmp/c.b64' % b[i:i + 3000])
    g.sh('base64 -d /data/local/tmp/c.b64 > /data/local/tmp/test_client; chmod 755 /data/local/tmp/test_client')
    for who in (0, 2000, 1010099):
        x = g.sh('/data/local/tmp/test_client %d' % who)
        check('the helper refuses another program (uid %d)' % who, 'refused' in x, x)
    check('install Dessert Cast', 'Success' in icons_test.install(g, open(os.path.join(ROOT, 'build/pc-cast/dessert-cast.apk'), 'rb').read()))
    g.sh('pm grant --user 10 %s android.permission.POST_NOTIFICATIONS; logcat -c' % PC)
    print('  codecs: ' + g.sh('dumpsys media.player | grep -o "[a-zA-Z0-9.]*avc[a-zA-Z0-9.]*" | sort -u').replace('\n', ' '), flush=True)

    g.sh('am start --user 10 --windowingMode 1 -n %s/.MainActivity' % PC)
    until(g, PC, 'eth9 · 192.168.77.1:7337', 40)
    ns = nodes(g, PC)
    shot(g, 'pc-ready')
    check('PC Cast shows its address', tb.find(ns, 'eth9 · 192.168.77.1:7337'), texts(ns))
    check('and that the helper is ready', tb.find(ns, 'Ready: the phone can control this laptop'), texts(ns))
    n = tb.find(ns, 'Settings')
    tb.tap(g, n)
    shot(g, 'pc-settings')
    tb.tap(g, until(g, PC, 'Done'))

    # the phone first: it waits until casting starts
    code = next(x[0].replace(' ', '') for x in ns if re.fullmatch(r'\d{3} \d{3}', x[0]) or re.fullmatch(r'Code( \d){6}', x[0])).replace('Code', '')
    g.sh('am start --user 10 --windowingMode 5 -n %s/.MainActivity' % PHONE)     # (a window: full screen, its picture would be a picture of itself)
    until(g, PHONE, 'Scan QR code', 15)
    time.sleep(2)
    shot(g, 'phone-pair')
    check('the phone app shows its first screen', tb.find(nodes(g, PHONE), 'Connect'), texts(nodes(g, PHONE)))
    wrong = '%06d' % ((int(code) + 1) % 1000000)

    g.sh('am start --user 10 --windowingMode 1 -n %s/.MainActivity' % PC)
    tb.tap(g, down_to(g, PC, 'Start casting'))
    check('Android asks whether the screen may be shared', g.wait('dumpsys window | grep mCurrentFocus', 'ShareScreenActivity', 20), g.sh('dumpsys window | grep mCurrentFocus'))
    time.sleep(2)
    shot(g, 'pc-ask')
    for word in ('Built-in Screen', 'Share'):       # (Google's own question for laptops: which screen, then Share)
        x = g.sh('uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; cat /data/local/tmp/ui.xml')
        b = re.search(r'(?:text|content-desc)="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"' % word, x)
        if check('the question has ' + word, b, x[-1500:]):
            g.sh('input tap %d %d' % ((int(b[1]) + int(b[3])) // 2, (int(b[2]) + int(b[4])) // 2))
            time.sleep(1)
    check('PC Cast waits for a phone', until(g, PC, 'Waiting for your phone', 20), texts(nodes(g, PC)) + [g.sh('logcat -d -s PCCast:* AndroidRuntime:E | tail -20')])
    shot(g, 'pc-waiting')
    print('  encoder: ' + g.sh('logcat -d -s PCCast:I | tail -2'), flush=True)

    def open_link(c):
        g.sh("am start --user 10 --windowingMode 5 -a android.intent.action.VIEW -d 'dessertcast://192.168.77.1:7337?c=%s' -p %s" % (c, PHONE))
        return until(g, PHONE, 'Connect', 15)
    open_link(wrong)
    tb.tap(g, down_to(g, PHONE, 'Connect'))
    check('a wrong code is refused', until(g, PHONE, 'The code is not right', 15), texts(nodes(g, PHONE)))
    shot(g, 'phone-wrong')
    open_link(code)
    shot(g, 'phone-filled')
    check('a scanned link is filled in, not followed', not g.sh('logcat -d -s PCCast:I | grep "phone gone.*Unknown"') and tb.find(nodes(g, PHONE), 'Press Connect'), texts(nodes(g, PHONE)))
    tb.tap(g, down_to(g, PHONE, 'Connect'))
    time.sleep(3)
    task = re.search(r'taskId=(\d+): %s/' % re.escape(PHONE), g.sh('am stack list'))
    if check('the phone app has a window', task):
        g.sh('am task resize %s 40 300 680 740' % task[1])
    time.sleep(5)
    shot(g, 'phone-live')
    x = g.sh('dumpsys window | grep mCurrentFocus')
    log = g.sh('logcat -d -s DessertCast:* PCCast:* AndroidRuntime:E CCodec:E MediaCodec:E | tail -25')
    conn = g.sh('cat /proc/net/tcp /proc/net/tcp6 | grep -ci ":1CA9.* 01 "')
    check('the phone is connected', int(conn or 0) >= 2, conn + log)

    # a touch on the picture arrives as a touch on the screen, at the same place of it: here beside the phone's window
    x = g.sh('uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; cat /data/local/tmp/ui.xml')
    v = re.search(r'content-desc="The laptop.s screen"[^>]*?bounds="\[(-?\d+),(-?\d+)\]\[(\d+),(\d+)\]"', x)
    if not check('the picture is there', v, x[-1500:]):
        return
    l, top, r, bottom = map(int, v.groups())
    w = min(r - l, (bottom - top) * W // H)
    h = w * H // W
    g.sh('(timeout 6 getevent -lt > /data/local/tmp/ev.txt 2>&1 </dev/null &) ; true')
    time.sleep(1)
    g.sh('input tap %d %d' % ((l + r - w) // 2 + w * 4 // 5, (top + bottom - h) // 2 + h * 3 // 4))
    time.sleep(6)
    ev = g.sh('grep -A400 "PC Cast virtual pointer" /data/local/tmp/ev.txt | grep -E "ABS_X|ABS_Y|BTN_TOUCH"')
    d = re.search(r'/dev/input/event\d+(?=\n  name:\s+"PC Cast)', g.sh('getevent -pl')) or re.search(r'(/dev/input/event\d+)\n\s+name:\s+"PC Cast', g.sh('getevent -il'))
    dev = (d.group(0).split('\n')[0] if d else 'none')
    mine = [l for l in g.sh('cat /data/local/tmp/ev.txt').splitlines() if dev + ':' in l]
    xs = [int(l.split()[-1], 16) for l in mine if 'ABS_X' in l]
    ys = [int(l.split()[-1], 16) for l in mine if 'ABS_Y' in l]
    check('a touch arrives at four fifths of the width', xs and abs(xs[0] - 26213) < 300, mine[:12] or ev)
    check('and at three quarters of the height', ys and abs(ys[0] - 24575) < 450, mine[:12])
    check('pressed and let go', any('BTN_TOUCH' in l and 'DOWN' in l for l in mine) and any('BTN_TOUCH' in l and 'UP' in l for l in mine), mine[:12])

    g.sh('am start --user 10 --windowingMode 1 -n %s/.MainActivity' % PC)
    ok = until(g, PC, 'RESOLUTION', 20)
    time.sleep(3)
    ns = nodes(g, PC)
    shot(g, 'pc-live')
    check('PC Cast shows the phone and the numbers', ok and tb.find(ns, 'Remote touch: on') and tb.find(ns, 'Mbps'), texts(ns))
    n = tb.find(ns, 'Remote touch: on')
    if n:
        tb.tap(g, n)
        check('touch can be switched off', until(g, PC, 'Remote touch: off', 5), texts(nodes(g, PC)))
    n = tb.find(nodes(g, PC), 'Stop casting')
    if n:
        tb.tap(g, n)
    check('casting stops', until(g, PC, 'Ready to cast', 15), texts(nodes(g, PC)))
    ns = nodes(g, PC)
    check('and the old code is gone', not any(x[0].replace('Code', '').replace(' ', '') == code for x in ns), texts(ns))
    bad = g.sh('logcat -d | grep -E "FATAL EXCEPTION|ANR in" -A 12 | grep -E "dessert86" | head')
    check('neither app crashed', not bad, g.sh('logcat -d -s AndroidRuntime:E | tail -40'))
    den = g.sh('dmesg | grep -a "avc:.*denied" | grep -aE "pccast|dessertcast|uinput" | tail -5')
    print('  denials: ' + (den or 'none'), flush=True)


def main():
    q.W = os.path.join(ROOT, 'build', 'qemu-pccast')
    q.NAME = 'dessert-qemu-pccast'
    os.makedirs(q.W, exist_ok=True)
    img, disk = sys.argv[2] if len(sys.argv) > 2 else None, os.path.join(q.W, 'run.img')
    if not img:
        tree = os.path.join(q.W, 'tree')
        shutil.rmtree(tree, ignore_errors=True)
        q.run(['cp', '-al', sys.argv[1], tree])
        for src, name in (('build/pc-cast/pc-cast.apk', 'pc-cast.apk'), ('build/pc-cast/uinput_helper', 'pc-cast-uinput-helper')):
            os.unlink(os.path.join(tree, name))      # (a hard link: the tree given stays as it is)
            shutil.copy(os.path.join(ROOT, src), os.path.join(tree, name))
        for name in ('hook.sh', 'pccast_install.sh', 'selinux_enforce.sh', 'selinux_enforce.cil'):     # (the scripts of this checkout)
            if os.path.exists(os.path.join(tree, name)):
                os.unlink(os.path.join(tree, name))
            shutil.copy(os.path.join(ROOT, 'usb', name), os.path.join(tree, name))
        cert = subprocess.run([sys.executable, os.path.join(ROOT, 'tools', 'apk_cert.py'), os.path.join(tree, 'pc-cast.apk')], check=True, capture_output=True, text=True).stdout.strip()
        f = os.path.join(tree, 'selinux_enforce.sh')
        text, n = re.subn(r'(?m)^DESSERT_SELINUX_CERT_CAST=.*$', 'DESSERT_SELINUX_CERT_CAST=' + cert, open(f).read())     # (the test key's)
        assert n == 1
        open(f, 'w').write(text)
        img = t.build(tree, True, 'PC_CAST=1')
    q.run(['cp', '--sparse=always', img, disk])
    shutil.copy(os.path.join(sys.argv[1], 'out', 'BOOTX64.EFI'), os.path.join(q.W, 'BOOTX64.EFI'))
    g = t.Guest(disk, 1, 480)
    if check('the system starts', g.up):
        g.wait('dumpsys window | grep mCurrentFocus', 'nexuslauncher', 120)
        time.sleep(40)      # Android is still busy with its first start
        g.sh('settings put global hide_error_dialogs 1')
        # A disk that has started before (IMAGE) waits at the choice of users.
        for _ in range(3):
            x = g.sh('uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; cat /data/local/tmp/ui.xml')
            b = re.search(r'(?:text|content-desc)="User"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x)
            if 'Use as guest' not in x:
                break
            g.sh('input tap %d %d' % (((int(b[1]) + int(b[3])) // 2, (int(b[2]) + int(b[4])) // 2) if b else (640, 365)))
            g.wait('dumpsys window | grep mCurrentFocus', 'nexuslauncher', 40)
            time.sleep(10)
        # A slow computer makes Google's own programs "not respond" in the first start, and that question stays on top of everything.
        # Close it and say so; what our apps do is checked at the end, from the log.
        for _ in range(4):
            x = g.sh('uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; cat /data/local/tmp/ui.xml')
            b = re.search(r'text="Wait"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x)
            if not b or 'responding' not in x:
                break
            print('  closed: ' + ''.join(re.findall(r'text="([^"]*responding[^"]*)"', x)[:1]), flush=True)
            g.sh('input tap %d %d' % ((int(b[1]) + int(b[3])) // 2, (int(b[2]) + int(b[4])) // 2))
            time.sleep(2)
        try:
            steps(g)
        except Exception as e:      # noqa: BLE001  (a missing button must not leave the machine running)
            shot(g, 'broken')
            check('the test ran to its end', False, repr(e))
        if os.environ.get('HOLD'):
            print('holding: port %d, container %s' % (g.port, q.NAME), flush=True)
            return
    g.off()
    print('PCCAST_QEMU_TEST_PASS' if not tb.fails else 'failed: ' + ', '.join(tb.fails))
    q.tidy(not tb.fails)
    sys.exit(bool(tb.fails))


if __name__ == '__main__':
    main()
