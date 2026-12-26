#!/usr/bin/env python3
"""qemu_arm_apps_test.py: does an ARM-only app run in the whole system with Google's Berberis, the translator that AMD laptops use?

    tools/qemu_arm_apps_test.py --usb TREE

TREE is a complete dessert/ folder (as for qemu_encryption_test.py, which this uses). Two starts of one disk with NATIVE_BRIDGE=ndk, SELinux
blocking on. The app is Google's Settings search (com.google.android.settings.intelligence), which has ARM64 libraries only.
  start 1   as we ship it: Settings search opens, stays open and finds settings
  start 2   without berberis_vdso.so: it must crash as in issue 117, or this test would prove nothing
Not here: games, a real AMD processor (tools/berberis-vdso/test/run.py --amd emulates one), graphics from ARM code.
Prints QEMU_ARM_APPS_TEST_PASS. Needs docker, /dev/kvm, about 6 GB of free memory and 15 GB of disk.
"""
import argparse, os, shutil, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q, qemu_encryption_test as t
APP = 'com.google.android.settings.intelligence'
FAULT = 'jni_trampolines.cc:319: CHECK failed'


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--usb', required=True)
    ap.add_argument('--timeout', type=int, default=600)
    a = ap.parse_args()
    q.W, q.NAME = os.path.join(q.ROOT, 'build', 'qemu-arm-apps'), 'dessert-qemu-arm-apps'
    os.makedirs(q.W, exist_ok=True)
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
            g.sh('am switch-user 10')   # a second start waits at the login screen
        check('the desktop user is running', g.wait('dumpsys activity users | grep "User #10"', 'RUNNING_UNLOCKED', 180))
        c = g.sh('getprop ro.dalvik.vm.native.bridge; /system/bin/getenforce; dmesg | grep -a "hook: native bridge"')
        check('Berberis is the translator, SELinux blocks', c.startswith('libndk_translation.so\nEnforcing'), c)
        check('our library is %s' % ('in place' if n == 1 else 'missing'), ('got its missing JNI table' if n == 1 else 'berberis_vdso.so missing') in c, c)
        time.sleep(20)
        g.sh('logcat -c; am force-stop --user 10 %s' % APP)
        started = g.sh('am start --user 10 -n %s/.modules.search.SearchActivity 2>&1' % APP)
        time.sleep(25)   # the first opening builds the index
        g.sh('input text display')
        time.sleep(12)
        g.screen('search%d' % n)
        pid = g.sh('pidof ' + APP)
        crash = g.sh('logcat -d -b all | grep -aE "%s|Fatal signal|FATAL EXCEPTION|E AndroidRuntime" | tail -12' % FAULT)
        libs = g.sh('cat /proc/$(pidof %s)/maps 2>/dev/null | grep -aoE "lib/arm64-v8a.*|/[^ ]*arm64/lib[^ ]*|/[^ ]*SettingsIntelligence[^ ]*" | sort -u | head -12' % APP)
        open(os.path.join(q.W, 'logcat%d.txt' % n), 'w').write(g.sh('logcat -d -b all | grep -aiE "berberis|ndk_translation|nativebridge|settings.intelligence|avc:|DEBUG" | tail -150'))
        if n == 1:
            check('Settings search runs', pid and FAULT not in crash, '%s | %s | %s' % (started, pid, crash))
            check('no crash of its process', 'settings.intelligence' not in crash and 'Fatal signal' not in crash, crash)
            check('it runs in the ARM translator', '/berberis/arm64/libnative_bridge_vdso.so' in libs, libs)
            c = g.sh('uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1; grep -o "text=\\"[^\\"]*\\"" /data/local/tmp/ui.xml')
            check('a search finds settings', 'External displays' in c or 'Display size' in c, c)
            c = g.sh('rm /dev/dessert-rw/stick/dessert/berberis_vdso.so; sync; ls /postinstall/dessert/berberis_vdso.so 2>&1')
            check('our library is taken away for start 2', 'No such file' in c, c)
        else:
            check('Settings search crashes as in issue 117', FAULT in crash or FAULT in g.sh('cat /postinstall/dessert/logs/boot-2/crash.txt | tr -d "\\000" | grep -a "%s" | tail -2' % FAULT), crash)
        check('shuts down by itself', g.off())
    print('QEMU_ARM_APPS_TEST_%s' % ('FAIL' if q.FAIL else 'PASS'))
    return 1 if q.FAIL else 0


if __name__ == '__main__':
    sys.exit(main())
