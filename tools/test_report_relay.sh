#!/bin/sh
# Tests of the automatic error reports' relay (tools/report-relay/worker.js) with a fake GitHub and KV. Needs Node 20+ (on WSL the
# Windows node.exe works). Prints REPORT_RELAY_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$ROOT/tools/report-relay/test.mjs
if command -v node >/dev/null 2>&1; then NODE=node
elif [ -x "/mnt/c/Program Files/nodejs/node.exe" ] && command -v wslpath >/dev/null 2>&1; then NODE="/mnt/c/Program Files/nodejs/node.exe"; T=$(wslpath -w "$T")
else echo "needs node (20 or newer)" >&2; exit 1; fi
"$NODE" "$T" || { echo "REPORT_RELAY_TEST FAILED"; exit 1; }
# the relay address built into the app (updater-app/build.sh reads tools/report-relay/url when tools/release.conf has none)
U=$(head -n 1 "$ROOT/tools/report-relay/url" 2>/dev/null)
echo "$U" | grep -qE '^https://[A-Za-z0-9.-]+\.workers\.dev/$' || { echo "FAIL: tools/report-relay/url is not the relay's https address"; exit 1; }
grep -q 'tools/report-relay/url' "$ROOT/updater-app/build.sh" || { echo "FAIL: updater-app/build.sh does not read tools/report-relay/url"; exit 1; }
grep -q '^id = "[0-9a-f]\{32\}"$' "$ROOT/tools/report-relay/wrangler.toml" || { echo "FAIL: wrangler.toml has no KV namespace id"; exit 1; }
echo REPORT_RELAY_TEST_PASS
