#!/bin/sh
# Host test for usb/gfxdiag.sh (the GPU frequency-ramp sampler for GFX_DEBUG) and its wiring in usb/hook.sh.
# Fake GPU sysfs files hold the frequencies; a fake dumpsys plays a wakefulness timeline; fake sleep advances
# the poll counter and /proc/uptime together.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
fail() { echo "FAIL: $*" >&2; [ -f "$T/out" ] && sed 's/^/  | /' "$T/out" >&2; exit 1; }

GT="$T/sys/class/drm/card0/gt/gt0"
mkdir -p "$GT" "$T/bin"
echo 100  > "$GT/rps_cur_freq_mhz"
echo 150  > "$GT/rps_act_freq_mhz"
echo 100  > "$GT/rps_min_freq_mhz"
echo 1300 > "$GT/rps_max_freq_mhz"
echo 100  > "$GT/rps_RPn_freq_mhz"
echo 1300 > "$GT/rps_RP0_freq_mhz"

echo 0 > "$T/poll"; echo 0 > "$T/uptime"
# wakefulness per poll (line poll+1); default Awake past the end. Screen asleep at poll 3, awake again at poll 4.
cat > "$T/timeline" <<'EOF'
Awake
Awake
Awake
Asleep
Awake
EOF

cat > "$T/bin/sleep" <<EOF
#!/bin/sh
n=\$(cat "$T/poll"); echo \$((n + 1)) > "$T/poll"
u=\$(cat "$T/uptime"); echo \$((u + 1)) > "$T/uptime"
EOF
cat > "$T/bin/dumpsys" <<EOF
#!/bin/sh
n=\$(cat "$T/poll")
w=\$(sed -n "\$((n + 1))p" "$T/timeline"); [ -n "\$w" ] || w=Awake
echo "  mWakefulness=\$w"
EOF
chmod +x "$T/bin/sleep" "$T/bin/dumpsys"

PATH="$T/bin:$PATH" DESSERT_SYSFS_ROOT="$T/sys" DESSERT_PROC_UPTIME="$T/uptime" \
  DESSERT_GFX_POLL=1 DESSERT_GFX_WINDOW=3 DESSERT_GFX_MAX_WINDOWS=3 DESSERT_GFX_LOOPS=6 \
  sh "$ROOT/usb/gfxdiag.sh" "$T/out"

grep -q "hardware min 100 MHz, max 1300 MHz" "$T/out" || fail "GPU min/max header"
grep -q "== boot: first 3s" "$T/out" || fail "boot window header"
grep -q "cur=100 act=150 min=100 max=1300" "$T/out" || fail "a frequency sample line"
grep -q "== wake 1" "$T/out" || fail "wake window after an Asleep -> Awake transition"
grep -q "done (2 windows)" "$T/out" || fail "end line with the window count"

# No Intel GPU present: records that and exits cleanly, writing no sample lines.
rm -rf "$T/sys"; : > "$T/out"; echo 0 > "$T/poll"; echo 0 > "$T/uptime"
PATH="$T/bin:$PATH" DESSERT_SYSFS_ROOT="$T/sys" DESSERT_PROC_UPTIME="$T/uptime" DESSERT_GFX_LOOPS=1 \
  sh "$ROOT/usb/gfxdiag.sh" "$T/out"
grep -q "no Intel GPU frequency files" "$T/out" || fail "no-GPU message"
grep -q "cur=" "$T/out" && fail "sampled although there was no GPU"

# wiring
grep -q 'service dessert_gfxdiag /system/bin/sh /postinstall/dessert/gfxdiag.sh /postinstall/dessert/logs/boot-$N/gfx-freq.txt' "$ROOT/usb/hook.sh" || fail "hook service"
grep -q '^\$DESSERT_GFXDIAG_START$' "$ROOT/usb/hook.sh" || fail "hook start line"
grep -q 'GFX_DEBUG:-0}" = 1 ]' "$ROOT/usb/hook.sh" || fail "GFX_DEBUG switch"
sed -n '/^service dessert_gfxdiag/,/^$/p' "$ROOT/usb/hook.sh" | grep -q 'seclabel u:r:shell:s0' || fail "seclabel"
sed -n '/^service dessert_gfxdiag/,/^$/p' "$ROOT/usb/hook.sh" | grep -q '^    disabled$' || fail "disabled (must start only on GFX_DEBUG)"
grep -q '#@option GFX_DEBUG' "$ROOT/usb/dessert.cfg" || fail "dessert.cfg option block"
for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh tools/build_windows.py; do
  grep -q 'gfxdiag.sh' "$ROOT/$f" || fail "gfxdiag.sh missing from $f"
done
sh -n "$ROOT/usb/gfxdiag.sh"
# Android's /system/bin/sh is mksh: a "|" inside a ${var%pattern} is alternation there
! grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(%%?|##?)[^}]*\|' "$ROOT/usb/gfxdiag.sh" || fail "a | inside a \${...} pattern (mksh alternation)"
echo GFXDIAG_TEST_PASS
