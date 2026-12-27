#!/bin/sh
# kernel/isa_emu_patch/bt_fixes.py on the real kernel source: applies once, a second run changes nothing, and the filter it adds, compiled
# here with small stand-ins for the kernel's types, clears only the LE Read Buffer Size v2 bit and only without ISO;
# the one for CSR clones clears exactly the five commands they never answer, and only for a controller btusb marked as such a clone;
# the one for the Intel 9560 clears exactly the LL Privacy feature bit, and only for a controller btusb marked (8087:0aaa).
# Needs the dessert-kbuild image and a kernel source volume (DESSERT_KERNEL_VOLUME). Prints BT_FIXES_TEST_PASS.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
VOL=${DESSERT_KERNEL_VOLUME:-dessert-ksrc}
docker run --rm -i -v "$VOL":/build:ro -v "$ROOT":/host:ro dessert-kbuild bash -s <<'EOF'
set -e
W=/tmp/k; mkdir -p $W/net/bluetooth $W/drivers/bluetooth $W/include/net/bluetooth; cd $W
cp /build/src/net/bluetooth/hci_core.c net/bluetooth/; cp /build/src/drivers/bluetooth/btusb.c drivers/bluetooth/
cp /build/src/include/net/bluetooth/hci.h include/net/bluetooth/
python3 /host/kernel/isa_emu_patch/bt_fixes.py $W
sha256sum net/bluetooth/hci_core.c drivers/bluetooth/btusb.c include/net/bluetooth/hci.h > 1; python3 /host/kernel/isa_emu_patch/bt_fixes.py $W | grep -c 'already applied' | grep -qx 7; sha256sum -c --quiet 1
[ "$(grep -c 'hci_user_channel_no_iso' net/bluetooth/hci_core.c)" = 2 ]
grep -q 'idVendor) != 0x33fa' drivers/bluetooth/btusb.c
[ "$(grep -c 'hci_user_channel_csr_clone' net/bluetooth/hci_core.c)" = 2 ]
grep -A3 'dessert: AX201 without USB persist' drivers/bluetooth/btusb.c | tr -d '\n' | grep -q '0x8087 &&.*0x0026)[[:space:]]*data->udev->persist_enabled = 0;'
[ "$(grep -c 'hci_user_channel_ll_privacy' net/bluetooth/hci_core.c)" = 2 ]
[ "$(grep -c '^	HCI_QUIRK_BROKEN_LL_PRIVACY,' include/net/bluetooth/hci.h)" = 1 ]
grep -A3 'dessert: Intel 9560 without LL Privacy' drivers/bluetooth/btusb.c | tr -d '\n' | grep -q '0x8087 &&.*0x0aaa)[[:space:]]*hci_set_quirk(hdev, HCI_QUIRK_BROKEN_LL_PRIVACY);'
{ cat <<'C'
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stddef.h>
typedef uint8_t u8;
typedef uint16_t u16;
#define BIT(n) (1u << (n))
#define HCI_EVENT_HDR_SIZE 2
#define HCI_EVENT_PKT 4
#define HCI_ACLDATA_PKT 2
#define HCI_EV_CMD_COMPLETE 0x0e
#define HCI_OP_READ_LOCAL_COMMANDS 0x1002
struct hci_ev_cmd_complete { u8 ncmd; uint16_t opcode; } __attribute__((packed));
#define HCI_OP_LE_READ_LOCAL_FEATURES 0x2003
#define HCI_LE_LL_PRIVACY 0x40
struct hci_dev { int iso, clone, jfp; };
#define HCI_QUIRK_BROKEN_READ_VOICE_SETTING 0
#define HCI_QUIRK_BROKEN_LL_PRIVACY 1
#define hci_test_quirk(d, q) ((q) ? (d)->jfp : (d)->clone)
struct sk_buff { u8 *data; unsigned len; int type; };
#define hci_skb_pkt_type(s) ((s)->type)
#define iso_capable(d) ((d)->iso)
#define bt_dev_info(d, ...) ((void)(d))
static unsigned get_unaligned_le16(const u8 *p) { return p[0] | p[1] << 8; }
C
awk '/^static u8 \*hci_user_channel_answer/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^static void hci_user_channel_no_iso/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^static void hci_user_channel_csr_clone/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^static void hci_user_channel_ll_privacy/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
cat <<'C'
static int fails;
/* returns how the reply changed: 0 = not at all, 1 = only the v2 bit was cleared, -1 = anything else */
static int run(int iso, int type, u8 ev, unsigned op, unsigned len)
{
	u8 b[70], o[70];
	struct hci_dev d = { iso };
	struct sk_buff s = { b, len, type };

	memset(b, 0xff, sizeof(b));
	b[0] = ev; b[1] = 68; b[2] = 1; b[3] = op; b[4] = op >> 8; b[5] = 0;
	memcpy(o, b, sizeof(b));
	hci_user_channel_no_iso(&d, &s);
	if (!memcmp(o, b, sizeof(b))) return 0;
	o[6 + 41] = 0xdf;	/* commands[] starts after event, length, ncmd, opcode, status */
	return memcmp(o, b, sizeof(b)) ? -1 : 1;
}
/* the same for the CSR clone filter: 1 = exactly its five commands were cleared (Core spec, Supported Commands: octet.bit 6.7, 9.2, 13.0, 18.2, 18.3) */
static int csr(int clone, int type, u8 ev, unsigned op, unsigned len)
{
	u8 b[70], o[70];
	struct hci_dev d = { 0, clone };
	struct sk_buff s = { b, len, type };

	memset(b, 0xff, sizeof(b));
	b[0] = ev; b[1] = 68; b[2] = 1; b[3] = op; b[4] = op >> 8; b[5] = 0;
	memcpy(o, b, sizeof(b));
	hci_user_channel_csr_clone(&d, &s);
	if (!memcmp(o, b, sizeof(b))) return 0;
	o[6 + 6] = 0x7f; o[6 + 9] = 0xfb; o[6 + 13] = 0xfe; o[6 + 18] = 0xf3;
	return memcmp(o, b, sizeof(b)) ? -1 : 1;
}
/* the same for the Intel 9560 filter, on a reply to LE Read Local Supported Features: 1 = exactly bit 6 of the first byte was cleared */
static int priv(int jfp, int type, u8 ev, unsigned op, u8 status, u8 first, unsigned len)
{
	u8 b[14], o[14];
	struct hci_dev d = { 0, 0, jfp };
	struct sk_buff s = { b, len, type };

	memset(b, 0xff, sizeof(b));
	b[0] = ev; b[1] = 12; b[2] = 1; b[3] = op; b[4] = op >> 8; b[5] = status; b[6] = first;
	memcpy(o, b, sizeof(b));
	hci_user_channel_ll_privacy(&d, &s);
	if (!memcmp(o, b, sizeof(b))) return 0;
	o[6] = first & 0xbf;
	return memcmp(o, b, sizeof(b)) ? -1 : 1;
}
static void t(const char *n, int got, int want) { printf("%s - %s\n", got == want ? "ok" : "FAIL", n); fails += got != want; }
int main(void)
{
	t("no ISO: only the v2 bit is cleared", run(0, 4, 0x0e, 0x1002, 70), 1);
	t("ISO controller: untouched", run(1, 4, 0x0e, 0x1002, 70), 0);
	t("another command's reply: untouched", run(0, 4, 0x0e, 0x1003, 70), 0);
	t("another event: untouched", run(0, 4, 0x0f, 0x1002, 70), 0);
	t("ACL data: untouched", run(0, 2, 0x0e, 0x1002, 70), 0);
	t("shortest reply that has the byte", run(0, 4, 0x0e, 0x1002, 48), 1);
	t("one byte too short: untouched", run(0, 4, 0x0e, 0x1002, 47), 0);
	t("CSR clone: exactly the five commands are cleared", csr(1, 4, 0x0e, 0x1002, 70), 1);
	t("CSR filter, any other controller: untouched", csr(0, 4, 0x0e, 0x1002, 70), 0);
	t("CSR filter, another command's reply: untouched", csr(1, 4, 0x0e, 0x1003, 70), 0);
	t("CSR filter, another event: untouched", csr(1, 4, 0x0f, 0x1002, 70), 0);
	t("CSR filter, ACL data: untouched", csr(1, 2, 0x0e, 0x1002, 70), 0);
	t("CSR filter, shortest reply that has the bytes", csr(1, 4, 0x0e, 0x1002, 25), 1);
	t("CSR filter, one byte too short: untouched", csr(1, 4, 0x0e, 0x1002, 24), 0);
	t("Intel 9560: exactly the LL Privacy bit is cleared", priv(1, 4, 0x0e, 0x2003, 0, 0xff, 14), 1);
	t("LL Privacy filter, any other controller: untouched", priv(0, 4, 0x0e, 0x2003, 0, 0xff, 14), 0);
	t("LL Privacy filter, bit not set: untouched", priv(1, 4, 0x0e, 0x2003, 0, 0xbf, 14), 0);
	t("LL Privacy filter, failed command: untouched", priv(1, 4, 0x0e, 0x2003, 1, 0xff, 14), 0);
	t("LL Privacy filter, another command's reply: untouched", priv(1, 4, 0x0e, 0x1003, 0, 0xff, 14), 0);
	t("LL Privacy filter, another event: untouched", priv(1, 4, 0x0f, 0x2003, 0, 0xff, 14), 0);
	t("LL Privacy filter, ACL data: untouched", priv(1, 2, 0x0e, 0x2003, 0, 0xff, 14), 0);
	t("LL Privacy filter, shortest reply that has the byte", priv(1, 4, 0x0e, 0x2003, 0, 0xff, 7), 1);
	t("LL Privacy filter, one byte too short: untouched", priv(1, 4, 0x0e, 0x2003, 0, 0xff, 6), 0);
	return fails != 0;
}
C
} > t.c
CC=$(command -v gcc || command -v cc || ls /build/inputs/clang-*/bin/clang | head -1)
$CC -Wall -o t t.c && ./t
EOF
echo BT_FIXES_TEST_PASS
