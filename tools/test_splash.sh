#!/bin/sh
# Host tests for dessert-splash (tools/bootsplash), the update screen of stage0 when "Legacy boot screen" is off, and its wiring.
# The updater's side (which steps it shows, rollback, refusal, a missing binary) is in tools/test_system_update.sh ("boot screen");
# the binary on a real kernel's framebuffer is tools/test_splash_qemu.py.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
FAILS=0
ok() { echo "ok - $*"; }
bad() { echo "FAIL: $*" >&2; FAILS=$((FAILS + 1)); }
check() { if eval "$2" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }
B=$ROOT/usb/installer/bin/dessert-splash

check "the binary is built from these sources (tools/build_splash.sh)" \
  "[ \"\$('$B' version)\" = \"\$(cat '$ROOT/tools/bootsplash/dessert_splash.c' '$ROOT/tools/bootsplash/make_assets.py' | sha256sum | cut -c1-64)\" ]"
check "static, so stage0 can run it" "file '$B' | grep -q 'statically linked'"

# frames: PPM of the asked size, the middle column drawn, the corners background
ppm_ok() { # FILE W H
  python3 - "$1" "$2" "$3" <<'EOF'
import sys
d = open(sys.argv[1], 'rb').read(); p = d.split(b'\n', 3); w, h = int(sys.argv[2]), int(sys.argv[3])
assert p[0] == b'P6' and p[1].split() == [str(w).encode(), str(h).encode()] and len(p[3]) == w * h * 3
px = lambda x, y: p[3][(y * w + x) * 3:(y * w + x) * 3 + 3]
bg = px(3, h - 3)
busy = sum(1 for y in range(h // 2 - h // 6, h // 2 + h // 6, 2) for x in range(w // 2 - w // 8, w // 2 + w // 8, 3)
           if max(abs(a - b) for a, b in zip(px(x, y), bg)) > 40)
assert busy > 200, busy
assert max(px(3, 3)) < 60 and max(bg) < 60
EOF
}
printf 'mode=progress\ntitle=Installing update\ntext=Installing files\nfooter=Update 202612211200\nfrom=55\nto=70\n' > "$T/p"
printf 'mode=done\ntitle=Update installed\ntext=Starting Project Dessert...\n' > "$T/d"
printf 'mode=error\ntitle=Update not installed\ntext=%s\n' "$(printf 'word %.0s' $(seq 1 120))" > "$T/e"
for s in 1366x768 1920x1080 1920x1280 2560x1600 3840x2160; do
  w=${s%x*}; h=${s#*x}
  for m in p d e; do
    check "render $m at $s" "'$B' render '$T/$m' '$T/$m-$s.ppm' $w $h 5 && ppm_ok '$T/$m-$s.ppm' $w $h"
  done
done
check "the done view differs from the progress view" "! cmp -s '$T/p-1920x1080.ppm' '$T/d-1920x1080.ppm'"
check "the bar creeps towards 'to' but stays below it" "'$B' render '$T/p' '$T/p0.ppm' 1920 1080 0.5 && '$B' render '$T/p' '$T/p9.ppm' 1920 1080 300 && ! cmp -s '$T/p0.ppm' '$T/p9.ppm'"
# anything it cannot use is ignored
head -c 4000 /dev/urandom > "$T/junk"
check "a junk status file draws the default screen" "'$B' render '$T/junk' '$T/j.ppm' 1920 1080 1 && ppm_ok '$T/j.ppm' 1920 1080"
check "a missing status file draws the default screen" "'$B' render '$T/none' '$T/n.ppm' 1920 1080 1 && ppm_ok '$T/n.ppm' 1920 1080"
printf 'mode=progress\nfrom=-50\nto=1e9\ntext=%s\n' "$(head -c 3000 /dev/zero | tr '\0' x)" > "$T/odd"
check "out-of-range numbers and an overlong line" "'$B' render '$T/odd' '$T/o.ppm' 1920 1080 2 && ppm_ok '$T/o.ppm' 1920 1080"
check "run without a framebuffer fails cleanly" "! SPLASH_FB='$T/nofb' '$B' run '$T/p' 2>'$T/err' && grep -q nofb '$T/err'"
check "run on a file that is not a framebuffer fails cleanly" "! SPLASH_FB='$T/p' '$B' run '$T/p' 2>'$T/err' && grep -q 'not a framebuffer' '$T/err'"

# wiring
check "dessert.cfg: the Toolbox switch, legacy on by default" "awk '/^#@option LEGACY_BOOT_SCREEN/,/^#@default/' '$ROOT/usb/dessert.cfg' | grep -qx '#@default 1' && awk '/^#@option LEGACY_BOOT_SCREEN/,/^#@default/' '$ROOT/usb/dessert.cfg' | grep -qx '#@type switch'"
check "early_patch.sh hides the console before the updater runs" "awk '/^dessert_quiet_console\$/ { q = NR } /^dessert_sysupdate_stage0\$/ { u = NR } END { exit !(q && u && q < u) }' '$ROOT/usb/early_patch.sh'"
check "early_patch.sh: only with LEGACY_BOOT_SCREEN=0, only as PID 1" "grep -qF '[ \"\$\$\" = 1 ] && [ \"\${LEGACY_BOOT_SCREEN:-1}\" = 0 ] || return 0' '$ROOT/usb/early_patch.sh'"
check "the binary ships in update sets (installer/ is in install.sh's DIRS)" "grep -q '^DIRS=.*installer' '$ROOT/usb/install.sh' && git -C '$ROOT' ls-files --error-unmatch usb/installer/bin/dessert-splash"

[ $FAILS = 0 ] && { echo SPLASH_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
