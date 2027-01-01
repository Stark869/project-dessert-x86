#!/usr/bin/env python3
"""qemu_ultrawide_test.py KERNEL -- ULTRAWIDE_HDMI's function in the Intel driver (kernel/small_changes.py, ULTRAWIDE) with a virtual screen.

There is no Intel HDMI output here, so the function is put into the kernel's own virtual screen (vkms). That one plays a monitor with 3440x1440 at
60 Hz (319.75 MHz) and an output with a limit, and drops what is too fast, as i915 does. Not covered: the call inside i915 (it is only compiled), and
a real monitor. DESSERT_KERNEL_VOLUME: the docker volume KERNEL was built in. Prints ULTRAWIDE_TEST_PASS; about 15 seconds.
"""
import os
import pathlib
import subprocess
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import guest  # noqa: E402
sys.path.insert(0, str(guest.ROOT / 'kernel'))
from small_changes import ULTRAWIDE  # noqa: E402

MONITOR = r'''
#include <linux/moduleparam.h>
''' + ULTRAWIDE + r'''
static int limit = 300000;
module_param(limit, int, 0600);

static int monitor_modes(struct drm_connector *connector)
{
	struct drm_display_mode *m;

	drm_add_modes_noedid(connector, 1920, 1200);
	m = drm_cvt_mode(connector->dev, 3440, 1440, 60, true, false, false);
	if (!m)
		return 0;
	m->clock = 319750;
	m->type |= DRM_MODE_TYPE_PREFERRED;
	drm_mode_probed_add(connector, m);
	return 1 + dessert_add_ultrawide(connector, limit);
}

static enum drm_mode_status monitor_mode_valid(struct drm_connector *connector, const struct drm_display_mode *mode)
{
	return mode->clock > limit ? MODE_CLOCK_HIGH : MODE_OK;
}

'''
STEPS = (('off', 'N', 300000), ('on', 'Y', 300000), ('again', 'Y', 300000), ('fast', 'Y', 600000), ('slow', 'Y', 165000), ('offagain', 'N', 300000))

kernel = pathlib.Path(sys.argv[1]).resolve()
check = guest.Checks()
with tempfile.TemporaryDirectory() as tmp:
    work = pathlib.Path(tmp)
    (work / 'monitor.c').write_text(MONITOR)
    (work / 'patch.py').write_text(r'''
p = '/tmp/v/vkms_connector.c'; s = open(p).read(); monitor = open('/dest/monitor.c').read()
for old, new in (('static const struct drm_connector_helper_funcs vkms_conn', monitor + 'static const struct drm_connector_helper_funcs vkms_conn'),
                 ('.get_modes    = vkms_conn_get_modes,', '.get_modes = monitor_modes, .mode_valid = monitor_mode_valid,')):
    assert s.count(old) == 1, old
    s = s.replace(old, new)
open(p, 'w').write(s)
''')
    subprocess.run(['docker', 'run', '--rm', '--network', 'none', '-v', os.environ.get('DESSERT_KERNEL_VOLUME', 'dessert-ksrc') + ':/build:ro',
                    '-v', f'{guest.ROOT}/kernel/ultrawide_test:/t:ro', '-v', f'{work}:/dest', 'dessert-kbuild', 'sh', '-ec', f'''
      C=$(ls -d /build/inputs/clang-r* | tail -n 1); export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib
      mkdir /tmp/v; cp /build/src/drivers/gpu/drm/vkms/*.[ch] /tmp/v/
      python3 /dest/patch.py
      sed 's/$(CONFIG_DRM_VKMS)/m/' /build/src/drivers/gpu/drm/vkms/Makefile | grep -v KUNIT > /tmp/v/Kbuild
      echo 'ccflags-y += -Wno-initializer-overrides -Wno-unused-function' >> /tmp/v/Kbuild
      make -s -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$(ls $C/bin/clang-[0-9]* | head -n 1) M=/tmp/v modules
      cp /tmp/v/vkms.ko /dest/
      gcc -static -O2 -Wall -I/build/src/include/uapi -idirafter /usr/include -o /dest/modes /t/modes.c 2>/dev/null || gcc -static -O2 -Wall -I/usr/include/libdrm -o /dest/modes /t/modes.c
      chown {os.getuid()} /dest/*'''], check=True)
    steps = ''.join(f'echo {on} > $P/dessert_ultrawide; echo {limit} > $P/limit; echo STEP {name}; /modes $CARD\n' for name, on, limit in STEPS)
    files = {'init': guest.SHELL + '''
insmod /vkms.ko && echo VKMS_OK; sleep 1; mdev -s
P=/sys/module/vkms/parameters; CARD=$(ls /dev/dri/card* /dev/card* 2>/dev/null | head -n 1)
''' + steps + '''echo STEP end
dmesg | grep -E 'BUG:|Oops|WARNING: CPU' && echo KERNEL_WARN || echo KERNEL_CLEAN
poweroff -f
''', 'vkms.ko': (work / 'vkms.ko').read_bytes(), 'modes': (work / 'modes').read_bytes()}
    text = guest.boot(work, kernel, guest.initramfs(files), cmdline='loglevel=4', kvm=os.access('/dev/kvm', os.W_OK), memory=512, seconds=90)
log = guest.ROOT / 'build/qemu_ultrawide_test.log'
log.parent.mkdir(exist_ok=True)
log.write_text(text)
found = {}
for line in text.splitlines():
    w = line.split()
    if w[:1] == ['STEP']:
        now = found.setdefault(w[1], [])
    elif w[:1] == ['MODE']:
        now.append((int(w[1]), int(w[2]), int(w[3]), int(w[4]), w[-1] == 'preferred'))


def wide(step):
    return [m for m in found.get(step, []) if m[:2] == (3440, 1440)]


check('VKMS_OK' in text, 'the virtual screen is there')
check(found.get('off') and not wide('off'), 'switched off: 3440x1440 is too fast and missing')
on = found.get('on', [])
check(len(wide('on')) == 1 and wide('on')[0][2] == 50 and wide('on')[0][3] <= 300000, f'switched on: 3440x1440 at 50 Hz {wide("on")}')
check(on and on[0][:2] == (3440, 1440) and [m[4] for m in on].count(True) == 1 and on[0][4], 'it comes first and is the only preferred one')
check(set(found.get('off', [])) and {m[:4] for m in found['off']} < {m[:4] for m in on}, 'every other mode is still there')
check(found.get('again') == on, 'asked again: the same list, nothing twice')
check(len(wide('fast')) == 1 and wide('fast')[0][2] == 60, "a fast output keeps the monitor's own 60 Hz")
check(found.get('slow') and not wide('slow'), 'an output too slow for 50 Hz gets nothing')
check(found.get('offagain') == found.get('off'), 'switched off again: as before')
check('KERNEL_CLEAN' in text, 'no kernel warning')
check.finish('ULTRAWIDE_TEST')
