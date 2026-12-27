#!/bin/sh
# Build "Dessert Linux apps" (linux/compositor-app, CapivaOS PcWayland: Linux windows as Android windows) into usb/apps/dessert-wayland.apk, which
# apps_install.sh installs at boot. Gradle build, release, R8.
#
# Needs (nothing is downloaded by this script itself; Gradle fetches its plugins and libraries from Google Maven and
# Maven Central into $GRADLE_USER_HOME on the first build):
#   GRADLE (default build/capiva-deps/gradle-8.11.1/bin/gradle, from services.gradle.org, sha256 f397b287...)
#   ~/Android/Sdk with platforms/android-35 and build-tools/35.0.0, a JDK 17
#   signing key DESSERT_LINUX_KEYSTORE (default ~/.config/dessert86/linux-app.p12, alias dessert-linux) and its password in
#   DESSERT_LINUX_KEYSTORE_PASS or the file next to it (linux-app.pass). Never inside the repository. The same key must
#   sign every build, or the laptop refuses the update until the app is uninstalled.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP=$ROOT/linux/compositor-app
DEPS=${CAPIVA_DEPS:-$(cd "$ROOT/../../.." 2>/dev/null && pwd)/build/capiva-deps}
[ -d "$DEPS" ] || DEPS=$ROOT/build/capiva-deps
GRADLE=${GRADLE:-$DEPS/gradle-8.11.1/bin/gradle}
export GRADLE_USER_HOME=${GRADLE_USER_HOME:-$DEPS/gradle-home}
KS=${DESSERT_LINUX_KEYSTORE:-$HOME/.config/dessert86/linux-app.p12}
case "$KS" in "$ROOT"/*) echo "the keystore must not be inside the repository" >&2; exit 1 ;; esac
[ -f "$KS" ] || { echo "no keystore $KS" >&2; exit 1; }
PASS=${DESSERT_LINUX_KEYSTORE_PASS:-$(cat "${KS%.p12}.pass" 2>/dev/null || true)}
[ -n "$PASS" ] || { echo "no keystore password" >&2; exit 1; }
VERSION_CODE=${VERSION_CODE:-$(( $(git -C "$ROOT" rev-list --count HEAD -- linux/compositor-app) + 1 ))}
OUT=$ROOT/usb/apps/dessert-wayland.apk

# The JNI library first (NDK + wayland-scanner in Docker; the libraries once: linux/build_compositor_libs.sh).
[ -f "$DEPS/android-x86_64/lib/libwayland-server.a" ] || sh "$ROOT/linux/build_compositor_libs.sh"
sh "$ROOT/linux/build_compositor_native.sh"
[ -f "$APP/local.properties" ] || printf 'sdk.dir=%s\n' "${ANDROID_HOME:-$HOME/Android/Sdk}" > "$APP/local.properties"
(cd "$APP" && "$GRADLE" --no-daemon -q assembleRelease \
  -PdessertKeystore="$KS" -PdessertKeystorePass="$PASS" -PdessertVersionCode="$VERSION_CODE" -PdessertVersionName="1.$VERSION_CODE" -PdessertJniDir="$DEPS/compositor-jni")
cp "$APP/build/outputs/apk/release/dessert-wayland-release.apk" "$OUT.part"
mv -f "$OUT.part" "$OUT"
echo "built $OUT ($(wc -c < "$OUT") bytes, version $VERSION_CODE)"
