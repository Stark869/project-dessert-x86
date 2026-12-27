#!/usr/bin/env python3
"""qemu_login_monitor_test.py: the PIN page on a monitor without copy protection (LOGIN_ON_MONITOR), with the whole system in QEMU.

    tools/qemu_login_monitor_test.py --usb TREE [--image IMG] [--only fixed,black,asks]

TREE is a complete dessert/ folder (as for qemu_selinux_test.py). The machine has a panel and a DisplayPort monitor without HDCP
(kernel/qemu-gpu/build.sh, DESSERT_QEMU_MONITOR), and the lid counts as closed. Starts of one disk, SELinux blocking on:
  fixed  a PIN is set; the PIN page is visible, and takes the PIN; another app's protected window is still black
  black  LOGIN_ON_MONITOR=0: Google's page, black: the test can see the fault
  asks   as black, without the content protection properties: Android asks for HDCP again on every frame (kernel/stable/0020 until #114)
Prints QEMU_LOGIN_MONITOR_TEST_PASS. Not here: a real dock, i915. Needs docker, /dev/kvm and about 6 GB of free memory.
"""
import argparse, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q, qemu_encryption_test as t
PIN, KMOD = '4711', '::dessert/modules/lib/modules/%s/extra/virtio-gpu.ko'
APK = '/system_ext/priv-app/SystemUITitan/SystemUITitan.apk'


def mt(*cmd):
    subprocess.run(['docker', 'run', '--rm', '-v', q.W + ':/w', '-v', q.ROOT + '/build:/b:ro', 'dessert-mtools', *cmd], check=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--usb', required=True); ap.add_argument('--image'); ap.add_argument('--only', default='fixed,black,asks')
    ap.add_argument('--timeout', type=int, default=600); ap.add_argument('--hold', action='store_true')
    a = ap.parse_args()
    q.W, q.NAME = os.path.join(q.ROOT, 'build', 'qemu-login'), 'dessert-qemu-login'
    os.makedirs(q.W, exist_ok=True)
    for m in ('1', 'hdcp'):
        if not os.path.exists(os.path.join(q.ROOT, 'build', 'qemu-gpu-' + m, 'virtio-gpu.ko')):
            q.run(['sh', q.ROOT + '/kernel/qemu-gpu/build.sh', q.ROOT + '/build/qemu-gpu-' + m], env=dict(os.environ, DESSERT_QEMU_MONITOR=m))
    os.environ['DESSERT_TEST_CFG'] = 'LEGACY_BOOT_SCREEN=0 SELINUX_ENFORCE=1'
    img, disk = a.image or t.build(a.usb, True), os.path.join(q.W, 'run.img')
    if a.only.startswith('fixed'):
        q.run(['cp', '--sparse=always', img, disk]); shutil.copy(os.path.join(a.usb, 'out', 'BOOTX64.EFI'), os.path.join(q.W, 'BOOTX64.EFI'))
    part = '/w/run.img@@%d' % q.gpt(disk)['DESSERTSYS']
    rel = os.listdir(os.path.join(a.usb, 'modules/lib/modules'))[0]
    for n, mode in enumerate(a.only.split(','), 1):
        mt('sh', '-c', 'mcopy -o -i %s /b/qemu-gpu-%s/virtio-gpu.ko %s && mcopy -n -i %s ::dessert/dessert.cfg /w/c.cfg; sed -i "/^LOGIN_ON_MONITOR/d" /w/c.cfg; '
           '%s mcopy -o -i %s /w/c.cfg ::dessert/dessert.cfg; rm -f /w/c.cfg' % (part, '1' if mode == 'asks' else 'hdcp', KMOD % rel, part,
           '' if mode == 'fixed' else 'echo LOGIN_ON_MONITOR=0 >> /w/c.cfg;', part))
        g = t.Guest(disk, n, a.timeout, gpu=',max_outputs=2')
        ck = lambda name, ok, detail='': q.check('%s: %s' % (mode, name), bool(ok), str(detail)[:700])
        ck('Android starts', g.up)
        if not g.up:
            break
        c = g.sh('/system/bin/getenforce; dmesg | grep -a LOGIN_ON_MONITOR; /system/bin/ls -lZ %s' % APK); print(c)
        ck('SELinux is blocking', c.startswith('Enforcing'), c)
        ck('SystemUI is %s' % ('patched' if mode == 'fixed' else "Google's"), ('SystemUI patched' in c) == (mode == 'fixed') and 'system_file' in c, c)
        if mode == 'fixed':
            ck('the desktop user is running', g.wait('dumpsys activity users | grep "User #10"', 'RUNNING_UNLOCKED', 180))
            c = g.sh('locksettings set-pin --user 10 %s 2>&1' % PIN); ck('a PIN can be set', 'set to' in c, c)
        g.sh('cmd device_state state 1; am switch-user 10')   # 1 = lid closed on a dock: the monitor is the main screen
        info = ''
        for _ in range(20):
            time.sleep(2)
            info = g.sh('dumpsys display | grep -aoE "mBaseDisplayInfo=DisplayInfo.*displayId 0, displayGroupId 0,( FLAG_[A-Z_]*,)*"')
            if info and 'Built-in' not in info: break
        ck('the main screen is a monitor without copy protection', info and 'Built-in' not in info and 'FLAG_SECURE' not in info, info)
        g.wait('dumpsys activity activities | grep -c "mCurrentUser=10\\|Launcher"; am get-current-user', '10', 60)
        for _ in range(3):   # the page closes by itself after a while
            g.sh('input keyevent KEYCODE_SLEEP; sleep 2; input keyevent KEYCODE_WAKEUP; sleep 2; wm dismiss-keyguard; sleep 2')
            secure = 'SECURE' in g.sh('dumpsys window NotificationShade | grep " fl="')
            lit = q.screendump(os.path.join(q.W, mode + '-pin.png'), 1)
            if secure or lit > 0.9: break
        print('  PIN page: protected=%s, lit %.3f' % (secure, lit))
        ask = 'logcat -c; sleep 10; logcat -d | grep -cE "HDCP requested, but|onComposerHalHdcpLevelsChanged"'
        if mode == 'fixed':
            ck('the PIN page is visible on the monitor', lit > 0.9 and not secure, lit)
            c = g.sh('input text %s; input keyevent ENTER; sleep 3; dumpsys window | grep isKeyguardShowing=' % PIN); ck('the PIN logs in', 'isKeyguardShowing=false' in c, c)
            g.sh('am start --user 10 -a android.app.action.CONFIRM_DEVICE_CREDENTIAL; sleep 4')
            lit, c = q.screendump(os.path.join(q.W, mode + '-other.png'), 1), g.sh('dumpsys window windows | grep " fl=.* SECURE"')
            ck("another app's protected window is still black", c and lit < 0.3, '%.3f %s' % (lit, c))
            n_ = int(g.sh(ask) or -1); ck('Android does not ask for HDCP over and over', 0 <= n_ <= 5, n_)
        else:
            ck("Google's PIN page is black on the monitor", lit < 0.05 and secure, lit)
            n_ = int(g.sh(ask) or -1); print('  HDCP asked %d times in 10 s' % n_)
            ck('Android %s' % ('asks for HDCP on every frame' if mode == 'asks' else 'does not ask for HDCP over and over'), n_ > 50 if mode == 'asks' else 0 <= n_ <= 5, n_)
        c = g.sh('logcat -d -b all | grep -aE "avc.*denied" | grep -aE "dessert_sysui|SystemUITitan"'); ck('SELinux refuses nothing around the patched app', not c, c)
        if a.hold:
            print('holding: root shell on 127.0.0.1:%d, container %s' % (g.port, q.NAME), flush=True); return 0
        ck('shuts down by itself', g.off())
    print('QEMU_LOGIN_MONITOR_TEST_' + ('PASS' if not q.FAIL else 'FAIL: ' + ', '.join(q.FAIL)))
    return 1 if q.FAIL else 0


if __name__ == '__main__':
    sys.exit(main())
