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
echo REPORT_RELAY_TEST_PASS
