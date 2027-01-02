#!/usr/bin/env python3
"""qemu_selinux_test.py: SELinux blocking (usb/selinux_enforce.sh) with the whole system in QEMU.

    tools/qemu_selinux_test.py --usb TREE [--off] [--encrypt] [--image IMG]

TREE is a complete dessert/ folder with a kernel that has the dessert_selinux_enforce switch (as for qemu_encryption_test.py, which this uses).
Two starts of one disk, SELINUX_ENFORCE=1 (or, with --off, the option left alone), /data encrypted or not. The same checks run in every mode, so
"on" can be compared with "off": build/qemu-selinux-<mode>/services.txt lists services and packages. Refusals go to denials.txt.
Not here: Wi-Fi, camera, sound, a real GPU, sleep, a Bluetooth chip (--bluetooth starts Bluetooth anyway, BLUETOOTH_CHECK=0; its app then crashes). tools/selinux_audit.py checks laptops' logs for those.
Prints QEMU_SELINUX_TEST_PASS. Needs docker, /dev/kvm and about 6 GB of free memory.
"""
import argparse, base64, gzip, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q, qemu_encryption_test as t
HERE = os.path.dirname(os.path.abspath(__file__))
APP = 'u:r:untrusted_app:s0:c1,c257,c512,c768'
HTML = '<html><body style="background:#0a0">webview</body></html>'


def push(g, data, dst):
    b = base64.b64encode(data).decode()
    g.sh(': > /data/local/tmp/b64')
    for i in range(0, len(b), 3000):
        g.sh('echo %s >> /data/local/tmp/b64' % b[i:i + 3000])
    g.sh('base64 -d /data/local/tmp/b64 > %s; chmod 755 %s' % (dst, dst))

RING = ('$SIG{PIPE}="IGNORE"; use IO::Socket::UNIX; my $s = IO::Socket::UNIX->new(Peer => "/q/mon.sock") or die; '
        'for my $i (0..600) { printf $s "screendump /q/ring%03d.ppm\\n", $i; $s->flush; select(undef, undef, undef, 0.25); }')


def shutdown_text(n):
    """Lit pixels in the last picture before the machine went off (None: no picture). The pictures are kept in shutdown<n>/."""
    d = os.path.join(q.W, 'shutdown%d' % n); os.makedirs(d, exist_ok=True)
    fs = sorted(f for f in os.listdir(q.W) if re.fullmatch(r'ring\d+\.ppm', f))
    lit = None
    for f in fs:
        os.replace(os.path.join(q.W, f), os.path.join(d, f))
        b = open(os.path.join(d, f), 'rb').read().split(b'\n', 3)
        if len(b) == 4 and len(b[3]) >= 3 * int(b[1].split()[0]) * int(b[1].split()[1]):
            lit = sum(1 for x in b[3][::7] if x > 24)
    return lit



def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--usb', required=True); ap.add_argument('--off', action='store_true'); ap.add_argument('--encrypt', action='store_true')
    ap.add_argument('--bluetooth', action='store_true', help='start Bluetooth although QEMU has no chip (BLUETOOTH_CHECK=0)')
    ap.add_argument('--image'); ap.add_argument('--timeout', type=int, default=600)
    a = ap.parse_args()
    mode = ('off' if a.off else 'on') + ('-enc' if a.encrypt else '') + ('-bt' if a.bluetooth else '')
    q.W = os.path.join(q.ROOT, 'build', 'qemu-selinux-' + mode); q.NAME = 'dessert-qemu-selinux'
    os.makedirs(q.W, exist_ok=True)
    os.environ['DESSERT_TEST_CFG'] = 'LEGACY_BOOT_SCREEN=0' + ('' if a.off else ' SELINUX_ENFORCE=1') + (' BLUETOOTH_CHECK=0' if a.bluetooth else '')
    img, disk = a.image or t.build(a.usb, not a.encrypt), os.path.join(q.W, 'run.img')
    subprocess.run(['docker', 'rm', '-f', q.NAME], capture_output=True)   # a failed run's machine would go on writing to this disk
    q.run(['cp', '--sparse=always', img, disk]); shutil.copy(os.path.join(a.usb, 'out', 'BOOTX64.EFI'), os.path.join(q.W, 'BOOTX64.EFI'))
    subprocess.run(['docker', 'run', '--rm', '-v', HERE + '/selinux_test:/s:ro', '-v', q.W + ':/o', 'dessert-kbuild', 'sh', '-c',
                    'gcc -static -nostdlib -Os -fno-stack-protector -fno-builtin -fno-tree-loop-distribute-patterns -o /o/as /s/as.c && gcc -static -s -Os -o /o/camchan /s/camchan.c && chown %d /o/as /o/camchan' % os.getuid()], check=True)
    sys.path.insert(0, os.path.join(HERE, 'vulkan-test')); import yv12; yv12.build(q.W)
    want = 'Permissive' if a.off else 'Enforcing'
    d, cat = '/data/media/10/Download', 'cat /data/media/10/Download/%s.txt 2>&1' % t.NAME_
    den = open(os.path.join(q.W, 'denials.txt'), 'w')
    for n in (1, 2):
        g, s = t.Guest(disk, n, a.timeout), 'start %d: ' % n
        ck = lambda name, ok, detail='': q.check(s + name, bool(ok), str(detail)[:600])
        ck('Android starts', g.up)
        if not g.up:
            break
        c = g.sh('/system/bin/getenforce; cat /sys/module/kernel/parameters/dessert_selinux_enforce; dmesg | grep -a "hook: selinux" | tail -2')
        ck('SELinux is %s' % want, c.startswith(want) and (a.off or 'blocking ON' in c), c)
        c = g.sh('getprop bluetooth.core.le.min_connection_interval_relaxed; getprop bluetooth.core.le.max_connection_interval_relaxed')
        ck('Bluetooth links keep a mouse\'s speed (9 to 12)', c.split() == ['9', '12'], c)
        c = g.sh('getprop ro.crypto.state'); ck('files are %sencrypted' % ('' if a.encrypt else 'not '), (c == 'encrypted') == a.encrypt, c)
        c = g.sh('grep " /data " /proc/mounts'); ck('files are kept on the disk, not in memory', ' ext4 ' in c, c)
        if n == 1:
            ck('the desktop user is running', g.wait('dumpsys activity users | grep "User #10"; ls -d ' + d, 'RUNNING_UNLOCKED', 180) and g.wait('ls -d %s/. 2>/dev/null' % d, d, 120))
            ck('a file can be written and read', t.SECRET in g.sh('echo %s > %s/%s.txt; %s' % (t.SECRET, d, t.NAME_, cat)))
            # usb/user_defaults.sh and usb/deep_doze.sh
            ck('notifications have a sound', g.wait('dumpsys audio 2>/dev/null | grep "mode (internal)"', 'NORMAL', 60), g.sh('cat /postinstall/dessert/logs/boot-*/user-defaults.txt'))
            c = g.sh('dumpsys package com.google.android.settings.intelligence | grep "BLUETOOTH_CONNECT: "'); ck('the Batteries widget may see Bluetooth devices', 'granted=true' in c, c)
            g.sh('echo test > /sys/power/wake_lock; input keyevent 223')   # the first start is busy: both can take some seconds
            ck('deep Doze in sleep', g.wait('cmd deviceidle get deep', 'IDLE', 20) and g.sh('sleep 5; cmd deviceidle get deep') == 'IDLE')
            g.sh('input keyevent 224'); ck('no Doze after it', g.wait('cmd deviceidle get deep', 'ACTIVE', 15), g.sh('dumpsys deviceidle | grep -E "^  m[SFL][a-zA-Z]*="'))
            g.sh('echo test > /sys/power/wake_unlock')
            push(g, open(os.path.join(q.W, 'as'), 'rb').read(), '/data/local/tmp/as.bin')
            push(g, open(os.path.join(HERE, 'selinux_test', 'rootchk.sh'), 'rb').read(), '/data/local/tmp/rootchk.sh')
            c = g.sh('cp /data/local/tmp/as.bin /data/local/tmp/as; chmod 755 /data/local/tmp/as; /data/local/tmp/as 10235 %s /system/bin/toybox head -3 /system/etc/hosts 2>&1' % APP)
            ck('an app can read /system/etc/hosts', 'localhost' in c, c)
            push(g, gzip.compress(open(os.path.join(q.W, 'camchan'), 'rb').read()), '/data/local/tmp/camchan.gz')
            g.sh('cd /data/local/tmp && gzip -dc camchan.gz > camchan; chmod 755 camchan')
            bridge = ' u:r:shell:s0' if a.off else ''   # the bridge's domain; Google's policy, which --off runs with, has no "dessert"
            c = g.sh('/data/local/tmp/camchan u:r:hal_camera_default:s0%s 2>&1' % bridge); ck('the camera service gets frames from our camera bridge', 'frames-ok' in c, c)
            c = g.sh('/data/local/tmp/camchan u:r:hal_sensors_default:s0%s 2>&1' % bridge); ck('another service %s' % ('gets them too (as today)' if a.off else 'does not'), ('frames-ok' in c) == a.off and ('Permission denied' in c) != a.off, c)
            for f in ('yv12_test', 'yv12.spv'):
                push(g, gzip.compress(open(os.path.join(q.W, f), 'rb').read()), '/data/local/tmp/%s.gz' % f)
            c = g.sh('cd /data/local/tmp && gzip -dc yv12_test.gz > yv12_test; gzip -dc yv12.spv.gz > yv12.spv; chmod 755 yv12_test; ./yv12_test yv12.spv 2>&1; echo "result: $?"', 90)
            print(c, flush=True); ck('a YV12 video frame can be drawn, colours right', 'YV12 WORKS' in c, c)
            c = g.sh('sh /data/local/tmp/rootchk.sh 2>&1', 90); print(c, flush=True)
            r = re.split(r'^== ', c, flags=re.M)
            root = next((x for x in r if x.startswith('root for the manager')), ''); other = next((x for x in r if x.startswith('root for another')), '')
            bug = next((x for x in r if x.startswith('sandboxed app that got')), '')
            ck('KernelSU: the manager gets root', 'uid=0' in root and 'modules-ok' in root and 'mount-ok' in root, root)
            ck('KernelSU: another app is refused', other and 'uid=0' not in other, other)
            ck('a broken app with uid 0 is %s' % ('not held back (as today)' if a.off else 'refused the disk, accounts and root folder'),
               a.off or all(re.search(re.escape(x) + ': Permission denied', bug) for x in ('/dev/block/nvme0n1', '/data/system/packages.xml', '/data/adb', '/data/system_ce/0')), bug)
            g.sh("echo '%s' > %s/p.html" % (HTML, d))
            g.sh('U=10; am start --user 10 -n com.android.htmlviewer/.HTMLViewerActivity -a android.intent.action.VIEW -t text/html -d file://%s/p.html 2>&1' % '/sdcard/Download'); time.sleep(20)
            c = g.sh('/system/bin/ps -A -o NAME | grep -E "webview_zygote|sandboxed_process|htmlviewer"'); g.screen('webview')
            ck('WebView starts its page process', 'webview_zygote' in c and 'sandboxed' in c, c)
            c = g.sh('am start --user 10 -n org.dessert86.updater/.MainActivity 2>&1 | tail -1; sleep 15; /system/bin/ps -AZ | grep "dessert86.updater"; ls /data/user/10/org.dessert86.updater/files', 60); g.screen('toolbox')
            ck('Dessert Toolbox talks to the updater', 'response.txt' in c and (a.off or 'u:r:dessert_app:' in c), c)
            # Settings > Clear app caches, as the app asks for it: a file in Chrome's cache folder has to go
            c = g.sh('D=/data/user/10/org.dessert86.updater; O=$(stat -c %u $D); C=/data/user/10/com.android.chrome/cache; W=$(stat -c %u ${C%/*}); mkdir -p $C; '
                     'dd if=/dev/zero of=$C/big bs=1048576 count=64 2>/dev/null; chown $W:$W $C $C/big; restorecon -R $C; rm -f $D/files/response.txt; '
                     'printf "dessert86-sysupdate-request 1\\nid 77\\naction clear-cache\\n" > $D/files/request.txt; chown $O:$O $D/files/request.txt; '
                     'setprop sys.dessert86.sysupdate 10.77; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do sleep 2; grep -qE "state (done|failed)" $D/files/response.txt && break; done; '
                     'cat $D/files/response.txt; ls -d $C/big', 90)
            ck('app caches can be cleared', 'state done' in c and re.search(r'^[1-9][0-9]*$', c, re.M) and 'No such file' in c, c)
            c = g.sh('K=/postinstall/dessert/apps/dessert86-keytest.apk; cp $K /data/local/tmp/k.apk; P=$(pm list packages | grep -i keytest | sed "s/package://"); pm uninstall $P; pm install /data/local/tmp/k.apk; pm list packages | grep -ic keytest', 90)
            ck('an app can be removed and installed', c.count('Success') == 2 and c.endswith('1'), c)
            # a report a person sends: its Bluetooth part asks system_server and the Bluetooth app, which must be able to answer into our pipe
            c = g.sh('mkdir -p /data/local/tmp/rep; SU_REPORT_ID=/data/local/tmp/rep/id sh /postinstall/dessert/sysupdate.sh report /postinstall/dessert /data/local/tmp/rep --desc test 2>&1 | tail -4; '
                     'cd /data/local/tmp/rep && tar xzf *.tar.gz; wc -l */system/bluetooth.txt; head -5 */system/bluetooth.txt; dumpsys bluetooth_manager 2>&1 | wc -l', 150)
            m = re.search(r'^(\d+) \S*bluetooth.txt', c, re.M)
            ck('a report %s' % ('holds the Bluetooth part' if a.bluetooth else 'is made'), (m and int(m.group(1)) > 0) if a.bluetooth else 'dessert86-report' in c or m, c)
            for app in ('com.android.settings', 'com.android.chrome', 'com.android.vending'):
                g.sh('monkey --pct-syskeys 0 -p %s -c android.intent.category.LAUNCHER 1 2>&1 | tail -1' % app); time.sleep(8)
                c = g.sh('pidof %s' % app); ck('%s opens' % app, c, g.sh('dumpsys window | grep mCurrentFocus'))
            c = g.sh('locksettings set-password --user 10 %s 2>&1' % t.PW); ck('a password can be set', 'set to' in c, c)
        else:
            time.sleep(20); before = g.sh(cat)
            if a.encrypt:
                ck('files are locked before the password', before and t.SECRET not in before, before)
            c = g.sh('locksettings verify --user 10 --old not-the-password 2>&1'); ck('a wrong password is refused', 'success' not in c.lower().replace('unsuccess', ''), c)
            c = g.sh('locksettings verify --user 10 --old %s 2>&1; %s' % (t.PW, cat)); ck('the right password opens the files', t.SECRET in c, c)
        c = g.sh('sleep 10; logcat -d -b crash | grep -aE "^.*(>>> .* <<<|Process: )" | sed "s/.*>>> //;s/ <<<.*//;s/.*Process: //;s/,.*//" | sort | uniq -c', 60)
        bad = [x for x in c.split('\n') if x.strip() and not (a.bluetooth and 'com.google.android.bluetooth' in x)]   # no chip here: with --bluetooth it crashes
        ck('nothing crashed%s' % (' (Bluetooth aside)' if a.bluetooth else ''), not bad, bad)
        c = g.sh('pm list features | grep -c "android.hardware.bluetooth"; service list | grep -c "bluetooth_manager:"; /system/bin/ps -A -o NAME | grep -c "^com.google.android.bluetooth"; dmesg | grep -ac "hook: no Bluetooth chip and"; dumpsys user | grep -c no_bluetooth')
        ck('Bluetooth is %s' % ('there' if a.bluetooth else 'off: the manager is there, its app is not'), (c.split()[0] == '2') if a.bluetooth else c.split()[:4] == ['2', '1', '0', '1'] and c.split()[4] != '0', c)
        c = g.sh('dmesg | grep -ac "starting service .zygote."; getprop | grep -E "init.svc\\..*restarting"'); ck('Android\'s core started once, nothing restarts', c == '1', c)
        den.write('== start %d\n%s\n' % (n, g.sh('logcat -d -b all | grep -a "avc:.*permissive=0" | sed -E "s/.*denied +(\\{[^}]*\\}).*scontext=u:r:([a-z0-9_]*):.*tcontext=u:[a-z_]*:([a-z0-9_]*):.*tclass=([a-z0-9_]*).*/\\2 \\3 \\4 \\1/" | sort | uniq -c | sort -rn'))); den.flush()
        den.write('refusals dropped by the log limit: %s\n' % g.sh('dmesg | grep -ao "audit_lost=[0-9]*" | tail -1')); den.flush()
        if n == 1:
            open(os.path.join(q.W, 'services.txt'), 'w').write(g.sh('service list | sed "s/^[0-9]*.//;s/:.*//" | sort; getprop | grep "init.svc\\." | grep -v pid | sort; pm list packages | sort') + '\n')
        g.screen('end%d' % n)
        # what is typed in Android must not reach the text console behind it (dessert-pctool console)
        g.sh("printf '\\033[2J\\033[H' > /dev/tty1")
        subprocess.run(['docker', 'exec', q.NAME, 'perl', '-e', 'use IO::Socket::UNIX; my $s = IO::Socket::UNIX->new(Peer => "/q/mon.sock") or die; sleep 1; '
                        'for (1..5) { print $s "sendkey x\\n"; select(undef, undef, undef, 0.3); } sleep 1;'], capture_output=True)
        c = g.sh('L=$(ls -d /postinstall/dessert/logs/boot-* | sort -t- -k2 -n | tail -1); grep -aho "console: keyboard.*" $L/kmsg.log | tail -1; echo "[$(tr -cd x < /dev/vcs1)]"')
        ck('typed keys stay out of the text console', 'console: keyboard off, echo off' in c and c.endswith('[]'), c)
        c = g.sh('getprop ro.dessert.legacy_boot_screen; /system/bin/ps -AZ | grep -c "u:r:dessert:s0"')
        ck('the black shutdown screen is on', c.startswith('0'), c)
        g.sh('input keyevent KEYCODE_WAKEUP'); time.sleep(2)   # a sleeping display shows QEMU's own message
        subprocess.run(['docker', 'exec', '-d', q.NAME, 'perl', '-e', RING])   # the last pictures before the machine is off: ring*.ppm
        ck('shuts down by itself', g.off())
        lit = shutdown_text(n); ck('no text while it shuts down', lit is not None and lit == 0, lit)
    print('QEMU_SELINUX_TEST_%s (%s)' % ('FAIL' if q.FAIL else 'PASS', mode))
    q.tidy(not q.FAIL)
    return 1 if q.FAIL else 0


if __name__ == '__main__':
    sys.exit(main())
