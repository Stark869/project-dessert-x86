#!/bin/sh
# build.sh on a fresh checkout: no fingerprint toolchain (docker images, clang volume) must not stop the build, the committed HALs are
# used (Discord report, 2026-12-24: "missing local dessert-erofs image"). A fake docker. Prints BUILD_FINGERPRINT_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d "${TMPDIR:-/tmp}/bfp.XXXXXX"); trap 'rm -rf "$T"' EXIT
FAILS=0; check() { if eval "$2"; then echo "ok - $1"; else echo "FAIL: $1"; FAILS=$((FAILS + 1)); fi; }
mkdir -p "$T/bin" "$T/r/fingerprint" "$T/r/usb" "$T/r/lapis/parts"; echo x > "$T/r/lapis/parts/system_a.img"
cat > "$T/bin/docker" <<'E'
#!/bin/sh
echo "$*" >> "$FAKE/calls"
case "$*" in *dessert-erofs*) [ -f "$FAKE/erofs" ];; *test\ -x*) [ -f "$FAKE/clang" ];; *) [ -f "$FAKE/kbuild" ];; esac
E
chmod +x "$T/bin/docker"
sed -n '/^if sh fingerprint\/build_image.sh --check/,/^fi$/p' "$ROOT/build.sh" > "$T/part.sh"
check "build.sh has the step" "[ -s '$T/part.sh' ]"
cp "$ROOT/fingerprint/build_image.sh" "$T/real.sh"
part() { (cd "$T/r" && say() { echo "$*"; } && die() { echo "ERROR $*"; exit 1; } && PATH=$T/bin:$PATH && export FAKE="$T" PATH && set -e && . "$T/part.sh") > "$T/out" 2>&1; }
chk() { (PATH=$T/bin:$PATH FAKE=$T sh "$T/r/fingerprint/build_image.sh" --check) >/dev/null 2>&1; }
cp "$T/real.sh" "$T/r/fingerprint/build_image.sh"
for f in dessert_fp dessert_fp_syna dessert_fp_cros dessert_fp_cv3 dessert_fp_533c; do
  check "usb/$f is committed" "git -C '$ROOT' ls-files --error-unmatch usb/$f >/dev/null 2>&1"; echo x > "$T/r/usb/$f"
done
check "fresh checkout: the build goes on with the committed HALs" "part && grep -q 'the committed usb/dessert_fp' '$T/out'"
: > "$T/erofs"; check "only the first image: still not a rebuild" "! chk"
: > "$T/kbuild"; check "a volume without clang: still not a rebuild" "! chk"
: > "$T/clang"; : > "$T/calls"; check "the whole toolchain: ready to rebuild, and --check builds nothing" "chk && ! grep -q 'fsck.erofs\|build.sh' '$T/calls'"
rm -f "$T/erofs" "$T/r/usb/dessert_fp_syna"; check "a missing HAL stops the build with the way back" "! part && grep -q 'git checkout -- usb/dessert_fp_syna' '$T/out'"
[ $FAILS = 0 ] && { echo BUILD_FINGERPRINT_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
