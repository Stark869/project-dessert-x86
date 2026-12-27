#!/bin/sh
# deploy_stick.sh must not copy over a stick that holds a published update set (dessert/system.manifest) unless --over-set is given.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
mkstick() { rm -rf "$T/vol"; mkdir -p "$T/vol/dessert"; for f in hook.sh stick_fat.sh sysupdate.sh; do cp "$ROOT/usb/$f" "$T/vol/dessert/$f"; done; }
fail() { echo "FAIL: $*" >&2; exit 1; }

# 1. a set stick with a file that differs: refused, nothing copied, system.manifest kept
mkstick; printf 'seq 202611222332\n' > "$T/vol/dessert/system.manifest"; echo old > "$T/vol/dessert/hook.sh"
rc=0; sh "$ROOT/tools/deploy_stick.sh" --no-eject "$T/vol" > "$T/out" 2>&1 || rc=$?
[ $rc = 2 ] || { cat "$T/out"; fail "expected exit 2 on a set stick, got $rc"; }
grep -q 'refusing: .* seq 202611222332' "$T/out" || fail "no refusal message"
grep -qx '  hook.sh' "$T/out" || fail "the differing file is not listed"
[ "$(cat "$T/vol/dessert/hook.sh")" = old ] || fail "hook.sh was copied anyway"
[ -f "$T/vol/dessert/system.manifest" ] || fail "system.manifest was removed"
# 2. --over-set: copies and drops system.manifest (the old behaviour, on request). And everything it copied is right (rc 0).
sh "$ROOT/tools/deploy_stick.sh" --no-eject --over-set "$T/vol" > "$T/out" 2>&1 || { cat "$T/out"; fail "--over-set did not end well"; }
cmp -s "$ROOT/usb/hook.sh" "$T/vol/dessert/hook.sh" || fail "--over-set did not copy hook.sh"
[ ! -f "$T/vol/dessert/system.manifest" ] || fail "--over-set kept a system.manifest that no longer describes the stick"
# 3. a stick without system.manifest: deployed as before
mkstick; echo old > "$T/vol/dessert/hook.sh"
sh "$ROOT/tools/deploy_stick.sh" --no-eject "$T/vol" > "$T/out" 2>&1 || { cat "$T/out"; fail "a deploy did not end well"; }
cmp -s "$ROOT/usb/hook.sh" "$T/vol/dessert/hook.sh" || fail "a stick without a set was not deployed"
grep -q refusing "$T/out" && fail "refused a stick without a set"
# 4. again: nothing left to do; the stick's own settings are untouched, the normal values are there
echo MINE=1 > "$T/vol/dessert/dessert.cfg"
sh "$ROOT/tools/deploy_stick.sh" --no-eject "$T/vol" > "$T/out" 2>&1 || fail "second deploy"
grep -q 'nothing to copy' "$T/out" || { cat "$T/out"; fail "the second deploy copied something"; }
[ "$(cat "$T/vol/dessert/dessert.cfg")" = MINE=1 ] || fail "dessert.cfg was replaced"
cmp -s "$ROOT/usb/dessert.cfg" "$T/vol/dessert/dessert.cfg.default" || fail "no dessert.cfg.default"
# 5. a set stick with nothing different keeps its system.manifest
printf 'seq 1\n' > "$T/vol/dessert/system.manifest"
sh "$ROOT/tools/deploy_stick.sh" --no-eject "$T/vol" > "$T/out" 2>&1 || fail "a set stick that is up to date"
[ -f "$T/vol/dessert/system.manifest" ] || fail "system.manifest went away without a change"
# 6. not a stick
if sh "$ROOT/tools/deploy_stick.sh" --no-eject "$T" > "$T/out" 2>&1; then fail "a folder without dessert/ was accepted"; fi
echo "DEPLOY_STICK_TEST_PASS"
