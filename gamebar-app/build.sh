#!/bin/sh
# Build Dessert Game Bar (gamebar-app) into usb/apps/dessert-gamebar.apk, which apps_install.sh installs at boot.
#   gamebar-app/build.sh           release build, signed with the Dessert app key
#   gamebar-app/build.sh --test    host tests only
# Offline: Gradle and the libraries come from build/capiva-deps (the main checkout's when this is a git worktree). CAPIVA_DEPS= and
# GRADLE= override. GRADLE_FLAGS (default --no-daemon).
# Signing key: DESSERT_GAMEBAR_KEYSTORE (default ~/.config/dessert86/linux-app.p12, alias dessert-linux), password in
# DESSERT_GAMEBAR_KEYSTORE_PASS or the .pass file next to it. Never inside the repository.
set -eu
APP=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$APP/.." && pwd)
MAIN=$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)/.." && pwd)
DEPS=${CAPIVA_DEPS:-$MAIN/build/capiva-deps}
GRADLE=${GRADLE:-$DEPS/gradle-8.11.1/bin/gradle}
[ -x "$GRADLE" ] || { echo "no Gradle at $GRADLE" >&2; exit 1; }
export GRADLE_USER_HOME=${GRADLE_USER_HOME:-$DEPS/gradle-home}
FLAGS=${GRADLE_FLAGS:---no-daemon}
[ -f "$APP/local.properties" ] || printf 'sdk.dir=%s\n' "${ANDROID_HOME:-$HOME/Android/Sdk}" > "$APP/local.properties"
cd "$APP"
if [ "${1:-}" = --test ]; then
  # shellcheck disable=SC2086
  "$GRADLE" $FLAGS --offline -q testDebugUnitTest
  python3 -I - "$APP/build/test-results/testDebugUnitTest" <<'PY'
import glob, sys, xml.etree.ElementTree as E
r = [E.parse(f).getroot() for f in glob.glob(sys.argv[1] + "/*.xml")]
n = sum(int(x.get("tests")) for x in r); bad = sum(int(x.get("failures")) + int(x.get("errors")) for x in r)
print(f"{n} tests, {bad} failed")
sys.exit(bad != 0 or n == 0)
PY
  exit 0
fi
KS=${DESSERT_GAMEBAR_KEYSTORE:-$HOME/.config/dessert86/linux-app.p12}
case "$KS" in "$ROOT"/*|"$MAIN"/*) echo "the keystore must not be inside the repository" >&2; exit 1 ;; esac
[ -f "$KS" ] || { echo "no keystore $KS" >&2; exit 1; }
PASS=${DESSERT_GAMEBAR_KEYSTORE_PASS:-$(cat "${KS%.p12}.pass" 2>/dev/null || true)}
[ -n "$PASS" ] || { echo "no keystore password" >&2; exit 1; }
VERSION_CODE=${VERSION_CODE:-$(( $(git -C "$ROOT" rev-list --count HEAD -- gamebar-app) + 1 ))}
OUT=${APK_OUT:-$ROOT/usb/apps/dessert-gamebar.apk}
# The password goes through the environment, not the command line.
export ORG_GRADLE_PROJECT_dessertKeystore="$KS" ORG_GRADLE_PROJECT_dessertKeystorePass="$PASS"
# shellcheck disable=SC2086
"$GRADLE" $FLAGS --offline -q assembleRelease -PdessertVersionCode="$VERSION_CODE" -PdessertVersionName="1.$VERSION_CODE"
cp build/outputs/apk/release/dessert-gamebar-release.apk "$OUT.part"
mv -f "$OUT.part" "$OUT"
echo "built $OUT ($(wc -c < "$OUT") bytes, version $VERSION_CODE)"
