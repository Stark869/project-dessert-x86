#!/bin/sh
# Tests of the Updater app's Google release watch (updater-app/src/org/dessert86/updater/core/GoogleWatch.java): fingerprint parsing,
# the check-in request (must equal tools/ota_check.py's byte for byte), the check-in answer, Google's recovery catalog, and reading
# an OTA package's metadata from its zip. Runs on the PC with a JDK and python3; no network.
#   sh tools/test_google_watch.sh      prints GOOGLE_WATCH_TEST_PASS
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${JAVA_HOME:-}" ] && PATH=$JAVA_HOME/bin:$PATH
command -v javac >/dev/null && command -v python3 >/dev/null || { echo "needs javac (JDK 17+), python3" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
die() { echo "FAIL: $*"; exit 1; }
FP=google/lapis/lapis:16/CL3B.260622.276.R4/16833189:user/release-keys

python3 -I - "$ROOT/tools" "$FP" "$T" <<'PY' || die "fixtures"
import importlib.util, json, os, sys, zipfile
tools, fp, t = sys.argv[1:4]
spec = importlib.util.spec_from_file_location('ota_check', os.path.join(tools, 'ota_check.py'))
oc = importlib.util.module_from_spec(spec); spec.loader.exec_module(oc)
open(os.path.join(t, 'checkin.hex'), 'w').write(oc.checkin_request(fp, 1750000000, 'lapis').hex())
cat = [
    {"name": "ASUS Googlebook 14", "device": "lapis", "channel": "STABLE", "dateupdated": "2026-11-01",
     "buildidentifier": "16833189_CL3B.260622.276.R4", "url": "https://example.com/lapis.zip", "note": "esc \" \\ é \n"},
    {"name": "Acer", "device": "moonstone", "channel": "STABLE", "buildidentifier": "17100000_CL3B.260622.400.R1",
     "url": "https://dl.google.com/x/moonstone.zip"},
    {"device": "lapis", "channel": "STABLE", "dateupdated": "2026-12-10", "buildidentifier": "17068098_CL3B.260622.301.R2",
     "url": "https://dl.google.com/dl/edgedl/device/recovery/lapis-user/17068098/recovery.zip", "zipfilesize": 7700000000, "x": [1, 2.5e3, True, None, {}]},
    {"device": "lapis", "buildidentifier": "notabuild"},
]
open(os.path.join(t, 'catalog.json'), 'w').write(json.dumps(cat, indent=1))
with zipfile.ZipFile(os.path.join(t, 'ota.zip'), 'w') as z:
    z.writestr(zipfile.ZipInfo('payload.bin'), b'CrAU' + os.urandom(300000), compress_type=zipfile.ZIP_STORED)
    z.writestr('payload_properties.txt', 'FILE_HASH=x\n', compress_type=zipfile.ZIP_DEFLATED)
    meta = ('ota-type=AB\npre-build=%s\npost-build=google/lapis/lapis:16/CL3B.260622.301.R2/17068098:user/release-keys\n'
            'post-security-patch-level=2026-12-01\npost-timestamp=1764000000\n' % fp)
    z.writestr('META-INF/com/android/metadata', meta, compress_type=zipfile.ZIP_DEFLATED)
PY

mkdir -p "$T/cls"
javac -encoding UTF-8 --release 8 -Xlint:-options -d "$T/cls" "$ROOT"/updater-app/src/org/dessert86/updater/core/*.java \
  "$ROOT/updater-app/test/org/dessert86/updater/core/GoogleWatchTest.java" || die "javac"
java -cp "$T/cls" org.dessert86.updater.core.GoogleWatchTest "$T" > "$T/java.log" 2>&1; R=$?
cat "$T/java.log"
[ $R = 0 ] && grep -qx GOOGLE_WATCH_JAVA_PASS "$T/java.log" || exit 1
echo GOOGLE_WATCH_TEST_PASS
