#!/bin/sh
# Host test for usb/dock_login.sh (DOCK_BEFORE_LOGIN: Thunderbolt docks at the login screen) and its wiring: a fake /sys and a fake logcat.
# Prints DOCK_LOGIN_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd); S=$ROOT/usb/dock_login.sh; H=$ROOT/usb/hook.sh; C=$ROOT/usb/dessert.cfg
T=$(mktemp -d "${TMPDIR:-/tmp}/dock.XXXXXX"); trap 'rm -rf "$T"' EXIT
FAILS=0; check() { if eval "$2"; then echo "ok - $1"; else echo "FAIL: $1"; [ -f "$T/log" ] && sed 's/^/   | /' "$T/log"; FAILS=$((FAILS + 1)); fi; }
mkdir -p "$T/bin"
# logcat: prints its divider like the real one, then the login line once $T/login exists, else waits like the real one
cat > "$T/bin/logcat" <<'E2'
#!/bin/sh
echo "--------- beginning of main"
while [ ! -e "$FAKE/login" ]; do sleep 0.1; done
echo "I Usb4Policy: usb4_policies::sysfs: Authorizing all external PCI devices"
E2
chmod +x "$T/bin/logcat"
D=$T/sys/bus/thunderbolt/devices
mk() { rm -rf "$T/sys" "$T/log" "$T/login" "$T/tmp"; mkdir -p "$D/domain0" "$D/0-0" "$D/0-1" "$D/0-0:1.1" "$T/tmp"
  echo user > "$D/domain0/security"; echo 1 > "$D/domain0/iommu_dma_protection"
  echo 0 > "$D/0-0/authorized"; echo 0 > "$D/0-1/authorized"; echo "WD19TB Thunderbolt Dock" > "$D/0-1/device_name"; }
run() { PATH=$T/bin:$PATH FAKE=$T DESSERT_SYSFS_ROOT=$T/sys DESSERT_DOCK_POLL=${POLL:-0.1} DESSERT_DOCK_MAX=${MAX:-10} DESSERT_DOCK_TMP=$T/tmp sh "$S" "$T/log"; }
auth() { cat "$D/$1/authorized"; }
soon() { _i=0; while [ $_i -lt 50 ]; do eval "$1" && return 0; sleep 0.1; _i=$((_i + 1)); done; return 1; }

mk; run & P=$!
check "a dock at the login screen is allowed" "soon '[ \$(auth 0-1) = 1 ]'"
check "the laptop's own controller (0-0) is not written" "[ \$(auth 0-0) = 0 ]"
echo 0 > "$D/0-1/authorized"; check "allowed again after Android's cut-off at its start" "soon '[ \$(auth 0-1) = 1 ]'"
mkdir "$D/0-3"; echo 0 > "$D/0-3/authorized"; check "a dock plugged in later is allowed too" "soon '[ \$(auth 0-3) = 1 ]'"
: > "$T/login"; wait $P
check "it ends at the first login" "grep -q 'first login' '$T/log'"
mkdir "$D/0-5"; echo 0 > "$D/0-5/authorized"; sleep 0.5; check "after the login new docks are left to Google's protection" "[ \$(auth 0-5) = 0 ]"
check "the log names the dock, the protection and the lower security" "grep -q 'WD19TB' '$T/log' && grep -q 'iommu_dma_protection=1' '$T/log' && grep -qi 'less secure' '$T/log'"
check "no temporary file stays" "[ -z \"\$(ls '$T/tmp')\" ]"
mk; : > "$T/login"; run; check "already logged in: nothing is allowed" "[ \$(auth 0-1) = 0 ]"
mk; MAX=1; run; MAX=; check "nobody logs in: it stops at the time limit" "grep -q 'time limit' '$T/log'"
check "and leaves no logcat behind" "! pgrep -f '$T/bin/logcat' >/dev/null"
mk; rm -rf "$T/sys/bus"; MAX=1; run; MAX=; check "a laptop without Thunderbolt: ends at once" "grep -q 'no Thunderbolt' '$T/log'"

# wiring
part() { sed -n '/^dessert_configure_dock_login() {/,/^}$/p' "$H"; }
start() { (log() { :; }; eval "$(part)"; [ -z "$1" ] || DOCK_BEFORE_LOGIN=$1; dessert_configure_dock_login; printf '%s' "$DESSERT_DOCK_START"); }
check "hook: off by default, off with 0" "[ -n \"\$(part)\" ] && [ -z \"\$(start '')\" ] && [ -z \"\$(start 0)\" ]"
check "hook: started only with 1" "[ \"\$(start 1)\" = '    start dessert_dock_login' ]"
check "hook: the start line is in the boot-completed list" "sed -n '/^on property:sys.boot_completed=1/,/^service/p' '$H' | grep -q '^\$DESSERT_DOCK_START\$'"
check "hook: service with a seclabel, disabled, oneshot" "[ \$(sed -n '/^service dessert_dock_login /,/^\$/p' '$H' | grep -cE '^    (seclabel u:r:shell:s0|disabled|oneshot)\$') = 3 ]"
check "dessert.cfg: a switch, off by default" "sed -n '/^#@option DOCK_BEFORE_LOGIN\$/,/^#DOCK/p' '$C' | grep -qx '#@default 0' && ! grep -q '^DOCK_BEFORE_LOGIN' '$C'"
check "dessert.cfg: the switch's text warns about security" "sed -n '/^#@option DOCK_BEFORE_LOGIN\$/,/^#DOCK/p' '$C' | grep -q '^#@help .*Warning: .*less secure'"
for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh; do check "$f ships it" "grep -q 'dock_login.sh' '$ROOT/$f'"; done
check "sh -n" "sh -n '$S' && sh -n '$H'"
[ $FAILS = 0 ] && { echo DOCK_LOGIN_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
