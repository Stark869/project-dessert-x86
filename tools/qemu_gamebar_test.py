#!/usr/bin/env python3
"""qemu_gamebar_test.py: Dessert Game Bar with the whole system in QEMU, SELinux blocking on (or, with --off, off).

    tools/qemu_gamebar_test.py --usb TREE [--off] [--image IMG]

TREE is a complete dessert/ folder (as for qemu_selinux_test.py). Two starts of one disk. Each: the app reaches its helper, the bar is drawn, and a
key held on the keyboard puts a finger on the screen in an app with a key profile, and lifts it again. Prints QEMU_GAMEBAR_TEST_PASS.
Not here: mouse aim, temperatures, real games. Needs docker, /dev/kvm and about 6 GB of free memory.
"""
import argparse, json, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q, qemu_encryption_test as t
P, CALC = 'org.dessert86.gamebar', 'com.google.android.calculator'
PROFILE = {'version': 1, 'package': CALC, 'label': 'Calculator', 'enabled': True,
           'controls': [{'kind': 'tap', 'id': 'a', 'x': 0.4, 'y': 0.6, 'radius': 0.03, 'key': 'key:51'}]}   # 51 = W


def monitor(line):
    subprocess.run(['docker', 'exec', q.NAME, 'perl', '-e', 'use IO::Socket::UNIX; my $s = IO::Socket::UNIX->new(Peer => "/q/mon.sock") or die; '
                    'print $s "%s\\n"; $s->flush; sleep 1;' % line], check=True, capture_output=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--usb', required=True); ap.add_argument('--off', action='store_true'); ap.add_argument('--image')
    ap.add_argument('--timeout', type=int, default=600)
    a = ap.parse_args()
    q.W = os.path.join(q.ROOT, 'build', 'qemu-gamebar' + ('-off' if a.off else '')); q.NAME = 'dessert-qemu-gamebar'
    os.makedirs(q.W, exist_ok=True)
    os.environ['DESSERT_TEST_CFG'] = '' if a.off else 'SELINUX_ENFORCE=1'
    img, disk = a.image or t.build(a.usb, True), os.path.join(q.W, 'run.img')
    q.run(['cp', '--sparse=always', img, disk]); shutil.copy(os.path.join(a.usb, 'out', 'BOOTX64.EFI'), os.path.join(q.W, 'BOOTX64.EFI'))
    files = '/data/user/10/%s/files' % P
    for n in (1, 2):
        g, s = t.Guest(disk, n, a.timeout), 'start %d: ' % n
        ck = lambda name, ok, detail='': q.check(s + name, bool(ok), str(detail)[:700])
        ck('Android starts', g.up)
        if not g.up:
            break
        c = g.sh('/system/bin/getenforce'); ck('SELinux is ' + ('Permissive' if a.off else 'Enforcing'), c == ('Permissive' if a.off else 'Enforcing'), c)
        ck('the helper runs', g.wait('pidof dessert_gamebar && echo up', 'up', 90), g.sh('getprop | grep gamebar; cat /postinstall/dessert/logs/boot-*/gamebar.txt'))
        if n == 2:   # after a restart the login screen waits until someone picks the user
            g.sh('am switch-user 10')
        ck('the desktop user is running', g.wait('dumpsys activity users | grep "User #10"', 'RUNNING_UNLOCKED', 180))
        if n == 1:
            ck('the app is installed', g.wait('pm list packages --user 10 ' + P, P, 180))
            g.sh("mkdir -p {f}/profiles; echo '{p}' > {f}/profiles/{c}.json; echo '{{\"on\": true}}' > {f}/bar-settings.json; U=$(stat -c %u /data/user/10/{a}); chown -R $U:$U {f}; restorecon -RF /data/user/10/{a}"
                 .format(f=files, p=json.dumps(PROFILE), c=CALC, a=P))
            g.sh('settings --user 10 put secure enabled_accessibility_services %s/org.lineageos.pckeymapper.KeyMapperService; settings --user 10 put secure accessibility_enabled 1' % P)
        ck('the app reaches its helper', g.wait('logcat -d -s GameBarHelper', 'app connected', 60), g.sh('logcat -d | grep -E "GameBar|gamebar" | tail -8'))
        c = g.sh('/system/bin/ps -AZ | grep -E "gamebar"')
        ck('both run in their own domains', a.off or ('u:r:dessert_app:' in c and 'u:r:dessert:' in c), c)
        g.sh('settings put global hide_error_dialogs 1; am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS; input keyevent BACK')   # Bluetooth crashes here: no chip
        g.sh('wm dismiss-keyguard; am start --user 10 -n %s/com.android.calculator2.Calculator' % CALC); time.sleep(10)
        c = g.sh('dumpsys window | grep mCurrentFocus'); ck('the calculator is in front', CALC in c, c)
        c = g.sh('dumpsys window windows | grep -c "package=%s"' % P); ck('the bar is drawn', c.isdigit() and int(c) > 0, c)
        touch = 'dumpsys input > /data/local/tmp/di; grep -A5 TouchStatesByDisplay /data/local/tmp/di | tr -s " \\n" " "'
        before = g.sh(touch); monitor('sendkey w 8000'); time.sleep(1); held = g.sh(touch); g.screen('held%d' % n); time.sleep(9); after = g.sh(touch)
        ck('holding the key puts a finger on the calculator', CALC not in before and CALC in held, (before, held))
        ck('letting go lifts it', CALC not in after, after)
        c = g.sh('logcat -d -s GameBarHelper GameBar | grep -E " [WEF] "'); ck('the helper reports no failure', not c, c)
        c = g.sh('logcat -d -b crash | grep -A4 "Process: %s"' % P); ck('the app did not crash', not c, c)
        c = g.sh('logcat -d -b all | grep -a "avc:.*permissive=0" | grep -aE "gamebar|dessert_app" | tail -5'); ck('no refusal names it', not c, c)
        print('  dropped by the log limit:', g.sh('dmesg | grep -ao "audit_lost=[0-9]*" | tail -1') or 'none', flush=True)
        ck('shuts down by itself', g.off())
    print('QEMU_GAMEBAR_TEST_%s (%s)' % ('FAIL' if q.FAIL else 'PASS', 'off' if a.off else 'on'))
    return 1 if q.FAIL else 0


if __name__ == '__main__':
    sys.exit(main())
