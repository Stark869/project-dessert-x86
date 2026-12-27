#!/bin/sh
# Build the AIDL v4 Goodix HAL against the Android libraries extracted from this image.
set -eu
C=${CLANG_DIR:-/build/inputs/clang-r584948b}
CC=${CC:-$C/bin/clang-22}
LD=${LD:-$C/bin/ld.lld}
READELF=${READELF:-$C/bin/llvm-readelf}
HOSTCC=${HOSTCC:-cc}
LIB_DIR=${LIB_DIR:-libs}
OUTPUT=${OUTPUT:-dessert_fp}

cd "$(dirname "$0")"
for lib in libc.so libdl.so libbinder_ndk.so liblog.so libcrypto.so; do
  [ -s "$LIB_DIR/$lib" ] || { echo "missing image-matched library: $LIB_DIR/$lib" >&2; exit 1; }
done
TMP=$(mktemp -d "${TMPDIR:-/tmp}/dessert-fp-build.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

$CC --target=x86_64-linux-android36 -O2 -fPIE -fstack-protector-strong -ffreestanding \
  -fvisibility=hidden -Wall -Wextra -Werror -c dessert_fp.c -o "$TMP/dessert_fp.o"
$LD -pie --dynamic-linker=/system/bin/linker64 -z noexecstack -z now -z relro --hash-style=gnu \
  --no-undefined -e _start -o "$OUTPUT" "$TMP/dessert_fp.o" -L"$LIB_DIR" \
  -lc -lbinder_ndk -llog -lcrypto -ldl
$READELF -h "$OUTPUT" | grep -q 'Type:.*DYN' || { echo "HAL is not a PIE executable" >&2; exit 1; }
# The same HAL for Synaptics Prometheus 06cb:00c4 sensors (synaptics.h in place of goodix.h).
SYNA_OUTPUT=${SYNA_OUTPUT:-${OUTPUT}_syna}
$CC --target=x86_64-linux-android36 -O2 -fPIE -fstack-protector-strong -ffreestanding \
  -fvisibility=hidden -Wall -Wextra -Werror -DDESSERT_FP_SYNAPTICS -c dessert_fp.c -o "$TMP/dessert_fp_syna.o"
$LD -pie --dynamic-linker=/system/bin/linker64 -z noexecstack -z now -z relro --hash-style=gnu \
  --no-undefined -e _start -o "$SYNA_OUTPUT" "$TMP/dessert_fp_syna.o" -L"$LIB_DIR" \
  -lc -lbinder_ndk -llog -lcrypto -ldl
$READELF -h "$SYNA_OUTPUT" | grep -q 'Type:.*DYN' || { echo "Synaptics HAL is not a PIE executable" >&2; exit 1; }
# The same HAL for ChromeOS fingerprint MCUs at /dev/cros_fp (crosfp.h in place of goodix.h).
CROS_OUTPUT=${CROS_OUTPUT:-${OUTPUT}_cros}
$CC --target=x86_64-linux-android36 -O2 -fPIE -fstack-protector-strong -ffreestanding \
  -fvisibility=hidden -Wall -Wextra -Werror -DDESSERT_FP_CROSFP -c dessert_fp.c -o "$TMP/dessert_fp_cros.o"
$LD -pie --dynamic-linker=/system/bin/linker64 -z noexecstack -z now -z relro --hash-style=gnu \
  --no-undefined -e _start -o "$CROS_OUTPUT" "$TMP/dessert_fp_cros.o" -L"$LIB_DIR" \
  -lc -lbinder_ndk -llog -lcrypto -ldl
$READELF -h "$CROS_OUTPUT" | grep -q 'Type:.*DYN' || { echo "CrosFP HAL is not a PIE executable" >&2; exit 1; }
# The same HAL for Broadcom ControlVault 3 readers 0a5c:5843 (controlvault.h in place of goodix.h).
CV3_OUTPUT=${CV3_OUTPUT:-${OUTPUT}_cv3}
$CC --target=x86_64-linux-android36 -O2 -fPIE -fstack-protector-strong -ffreestanding \
  -fvisibility=hidden -Wall -Wextra -Werror -DDESSERT_FP_CONTROLVAULT -c dessert_fp.c -o "$TMP/dessert_fp_cv3.o"
$LD -pie --dynamic-linker=/system/bin/linker64 -z noexecstack -z now -z relro --hash-style=gnu \
  --no-undefined -e _start -o "$CV3_OUTPUT" "$TMP/dessert_fp_cv3.o" -L"$LIB_DIR" \
  -lc -lbinder_ndk -llog -lcrypto -ldl
$READELF -h "$CV3_OUTPUT" | grep -q 'Type:.*DYN' || { echo "ControlVault HAL is not a PIE executable" >&2; exit 1; }
$READELF -d "$OUTPUT" | grep -E 'NEEDED|FLAGS'
$HOSTCC -std=c11 -O2 -Wall -Wextra -Werror -o "$TMP/goodix_test" goodix_test.c
"$TMP/goodix_test"
$HOSTCC -std=c11 -O2 -Wall -Wextra -Werror -o "$TMP/goodix_sim_test" goodix_sim_test.c
"$TMP/goodix_sim_test"
$HOSTCC -std=c11 -O2 -Wall -Wextra -Werror -o "$TMP/fp_log_test" fp_log_test.c
"$TMP/fp_log_test"
$HOSTCC -std=c11 -O2 -Wall -Wextra -Werror -o "$TMP/focaltech_test" focaltech_test.c
(cd "$TMP" && ./focaltech_test)	# it writes a small file in the current directory
CRYPTO_FLAGS=$(pkg-config --cflags --libs libcrypto 2>/dev/null || printf '%s' '-lcrypto')
# shellcheck disable=SC2086
$HOSTCC -std=c11 -O2 -Wall -Wextra -Werror -o "$TMP/validity_test" validity_test.c $CRYPTO_FLAGS
"$TMP/validity_test"
$HOSTCC -std=gnu11 -O2 -Wall -Wextra -Werror -o "$TMP/crosfp_sim_test" crosfp_sim_test.c
"$TMP/crosfp_sim_test" >/dev/null
# shellcheck disable=SC2086
$HOSTCC -std=gnu11 -O2 -Wall -Wextra -Werror -o "$TMP/controlvault_sim_test" controlvault_sim_test.c $CRYPTO_FLAGS
"$TMP/controlvault_sim_test" | tail -1
