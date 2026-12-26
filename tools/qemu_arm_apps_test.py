#!/usr/bin/env python3
"""qemu_arm_apps_test.py: does an ARM-only app run in the whole system with Google's Berberis, the translator that AMD laptops use?

    tools/qemu_arm_apps_test.py --usb TREE

TREE is a complete dessert/ folder (as for qemu_encryption_test.py, which this uses). Two starts of one disk with NATIVE_BRIDGE=ndk, SELinux
blocking on. The app is ours (tools/berberis-vdso/test/apk): an ARM64 library with a JNI_OnLoad, calls both ways between Java and ARM code.
  start 1   as we ship it: the app shows what its ARM code answered; Google's Settings search finds settings
  start 2   without berberis_vdso.so: the app must crash as in issue 117, or this test would prove nothing
Settings search is no proof of the fix: here it finds settings without loading its ARM library, so it also works in start 2.
Not here: games, a real AMD processor (tools/berberis-vdso/test/run.py --amd emulates one), graphics from ARM code.
Prints QEMU_ARM_APPS_TEST_PASS. Needs docker, /dev/kvm, the Android SDK and NDK, about 6 GB of free memory and 15 GB of disk.
"""
import argparse, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q, qemu_encryption_test as t, qemu_selinux_test as s
APP, SEARCH = 'org.dessert86.armtest', 'com.google.android.settings.intelligence'
FAULT, ANSWER = 'jni_trampolines.cc:319: CHECK failed: 0 != 0', 'ARM64 code ran: hello, sum 42'


def settle(g, limit=300):
    """Wait until the first start's work is done: an overloaded machine shows "isn't responding" windows over the app."""
    end = time.time() + limit
    while time.time() < end:
        if float((g.sh('cat /proc/loadavg').split() or ['99'])[0]) < 6:
            return True
        time.sleep(10)
    return False


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--usb', required=True)
    ap.add_argument('--timeout', type=int, default=600)
    a = ap.parse_args()
    q.W, q.NAME = os.path.join(q.ROOT, 'build', 'qemu-arm-apps'), 'dessert-qemu-arm-apps'
    os.makedirs(q.W, exist_ok=True)
    apk = os.path.join(q.W, 'apk')
    subprocess.run(['sh', os.path.join(q.ROOT, 'tools/berberis-vdso/test/apk/build.sh'), apk], check=True)
    os.environ['DESSERT_TEST_CFG'] = 'NATIVE_BRIDGE=ndk SELINUX_ENFORCE=1'
    disk = os.path.join(q.W, 'run.img')
    os.replace(t.build(a.usb, True), disk)
    shutil.copy(os.path.join(a.usb, 'out', 'BOOTX64.EFI'), os.path.join(q.W, 'BOOTX64.EFI'))
    for n in (1, 2):
        g = t.Guest(disk, n, a.timeout)

        def check(name, good, detail=''):
            q.check('start %d: %s' % (n, name), bool(good), str(detail)[-1500:])
        check('Android starts', g.up)
        if not g.up:
            break
        if n > 1:
            g.sh('am switch-user 10; input keyevent KEYCODE_WAKEUP')   # a second start waits at the login screen
        check('the desktop user is running', g.wait('dumpsys activity users | grep "User #10"', 'RUNNING_UNLOCKED', 180))
        c = g.sh('getprop ro.dalvik.vm.native.bridge; /system/bin/getenforce; dmesg | grep -a "hook: native bridge"')
        check('Berberis is the translator, SELinux blocks', c.startswith('libndk_translation.so\nEnforcing'), c)
        check('our library is %s' % ('in place' if n == 1 else 'missing'), ('got its missing JNI table' if n == 1 else 'berberis_vdso.so missing') in c, c)
        check('Android has settled', settle(g), g.sh('cat /proc/loadavg'))
        g.sh('input keyevent KEYCODE_HOME')
        if n == 1:
            s.push(g, open(os.path.join(apk, 'armtest.apk'), 'rb').read(), '/data/local/tmp/armtest.apk')
            c = g.sh('pm install --user 10 /data/local/tmp/armtest.apk 2>&1; dumpsys package %s | grep primaryCpuAbi' % APP, 120)
            check('an ARM-only app can be installed', 'Success' in c and 'arm64-v8a' in c, c)
        g.sh('logcat -c')
        g.sh('am start --user 10 -n %s/.Main' % APP)
        time.sleep(15)
        g.screen('app%d' % n)
        c = g.sh('echo "pid [$(pidof %s)]"; logcat -d -b all | grep -aE "ArmTest|jni_trampolines|Fatal signal|FATAL EXC|avc:.*(armtest|vdso)" | tail -12' % APP)
        if n == 1:
            check('its ARM code ran and answered', ANSWER in c, c)
            check('it stays open, no crash, nothing refused', 'pid []' not in c and 'Fatal' not in c and 'FATAL' not in c and 'avc:' not in c, c)
            g.sh('am start --user 10 -n %s/.modules.search.SearchActivity' % SEARCH)
            time.sleep(25)   # the first opening builds the index
            g.sh('input text display')
            time.sleep(12)
            g.screen('search')
            c = g.sh('uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; grep -o "text=\\"[^\\"]*\\"" /data/local/tmp/ui.xml')
            check('Settings search finds settings', 'External displays' in c or 'Display size' in c, c)
            c = g.sh('rm /dev/dessert-rw/stick/dessert/berberis_vdso.so; sync; ls /postinstall/dessert/berberis_vdso.so 2>&1')
            check('our library is taken away for start 2', 'No such file' in c, c)
        else:
            check('the app crashes as in issue 117', 'pid []' in c and FAULT in c and ANSWER not in c, c)
        check('shuts down by itself', g.off())
    print('QEMU_ARM_APPS_TEST_%s' % ('FAIL' if q.FAIL else 'PASS'))
    return 1 if q.FAIL else 0


if __name__ == '__main__':
    sys.exit(main())
