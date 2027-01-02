#!/bin/sh
# kernel/isa_emu_patch/bt_fixes.py on the real kernel source: applies once, a second run changes nothing, and the filter it adds, compiled
# here with small stand-ins for the kernel's types, clears only the LE Read Buffer Size v2 bit and only without ISO;
# the one for CSR clones clears exactly the five commands they never answer, and only for a controller btusb marked as such a clone;
# the one for the Intel 9560 clears exactly the LL Privacy feature bit, and only for a controller btusb marked (8087:0aaa).
# a reset from user space during the first setup is noted, the controller announced at once, and done only when that setup fails;
# a controller's number is given back when it is removed, once.
# an answer to a command nobody waits for (QCA6174 answers twice) becomes an empty one; every other answer stays as it is.
# on Intel's oldest chips an LE scan gets half of its interval at most, and no other command or chip is touched.
# Needs the dessert-kbuild image and a kernel source volume (DESSERT_KERNEL_VOLUME). Prints BT_FIXES_TEST_PASS.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
VOL=${DESSERT_KERNEL_VOLUME:-dessert-ksrc}
docker run --rm -i -v "$VOL":/build:ro -v "$ROOT":/host:ro dessert-kbuild bash -s <<'EOF'
set -e
W=/tmp/k; mkdir -p $W/net/bluetooth $W/drivers/bluetooth $W/include/net/bluetooth; cd $W
cp /build/src/net/bluetooth/hci_core.c /build/src/net/bluetooth/hci_sysfs.c /build/src/net/bluetooth/hci_sock.c net/bluetooth/; cp /build/src/drivers/bluetooth/btusb.c /build/src/drivers/bluetooth/btintel.c drivers/bluetooth/
cp /build/src/include/net/bluetooth/hci.h /build/src/include/net/bluetooth/hci_core.h include/net/bluetooth/
python3 /host/kernel/isa_emu_patch/bt_fixes.py $W
sha256sum drivers/bluetooth/btintel.c net/bluetooth/hci_core.c net/bluetooth/hci_sysfs.c net/bluetooth/hci_sock.c drivers/bluetooth/btusb.c include/net/bluetooth/hci.h include/net/bluetooth/hci_core.h > 1; python3 /host/kernel/isa_emu_patch/bt_fixes.py $W | grep -c 'already applied' | grep -qx 21; sha256sum -c --quiet 1
[ "$(grep -c 'hci_user_channel_no_iso' net/bluetooth/hci_core.c)" = 2 ]
[ "$(grep -c 'hci_user_channel_scan_half(' net/bluetooth/hci_core.c)" = 2 ]
sed -n '/^static int btintel_legacy_rom_setup/,/^}/p' drivers/bluetooth/btintel.c | grep -q 'hci_set_quirk(hdev, HCI_QUIRK_LE_SCAN_HALF)'; [ "$(grep -c LE_SCAN_HALF drivers/bluetooth/btintel.c)" = 1 ]
grep -q 'idVendor) != 0x33fa' drivers/bluetooth/btusb.c
[ "$(grep -c 'hci_user_channel_csr_clone' net/bluetooth/hci_core.c)" = 2 ]
grep -A3 'dessert: AX201 without USB persist' drivers/bluetooth/btusb.c | tr -d '\n' | grep -q '0x8087 &&.*0x0026)[[:space:]]*data->udev->persist_enabled = 0;'
[ "$(grep -c 'hci_user_channel_ll_privacy' net/bluetooth/hci_core.c)" = 2 ]
# awake from the start of the first setup until hci_power_on() is through, whichever way it ends (tools/qemu_bt_setup_sleep_test.py)
grep -A1 'pm_wakeup_dev_event(&hdev->dev, 10000, false)' net/bluetooth/hci_core.c | grep -q 'queue_work(hdev->req_workqueue, &hdev->power_on)'
grep -A1 '^	hci_power_on(work);' net/bluetooth/hci_core.c | grep -q 'pm_relax(&hdev->dev)'; grep -q 'INIT_WORK(&hdev->power_on, hci_power_on_awake)' net/bluetooth/hci_core.c
[ "$(grep -c 'hci_user_channel_sent(\|hci_user_channel_unasked(' net/bluetooth/hci_core.c)" = 5 ]	# two functions, two calls, one comment
[ "$(grep -c 'hci_reset_put_off(' net/bluetooth/hci_sysfs.c)" = 2 ]; ! grep -q 'hci_reset_not_needed\|msleep' net/bluetooth/hci_sysfs.c
grep -B1 'hdev->reset(hdev)' net/bluetooth/hci_sysfs.c | grep -q 'atomic_set(&hci_missed_index, hdev->id)'
[ "$(sed -n '/^int hci_register_dev/,/^}/p' net/bluetooth/hci_core.c | grep -A1 'atomic_cmpxchg(&hci_missed_index, hdev->id, -1) == hdev->id' | grep -c hci_announce_soon)" = 1 ]
sed -n '/^void hci_unregister_dev/,/^}/p' net/bluetooth/hci_core.c > un.c; grep -q 'disable_delayed_work_sync(&hdev->announce)' un.c; grep -A1 HCI_USER_CHANNEL un.c | grep -q 'atomic_set(&hci_missed_index, hdev->id)'
[ "$(grep -c 'hci_sock_wait_setup(' net/bluetooth/hci_sock.c)" = 2 ]; sed -n '/^static int hci_sock_wait_setup/,/^}/p' net/bluetooth/hci_sock.c > wait.c
sed -n '/^void hci_unregister_dev/,/^}/p' net/bluetooth/hci_core.c | grep -c 'ida_free(&hci_index_ida' | grep -qx 1
! sed -n '/^void hci_release_dev/,/^}/p' net/bluetooth/hci_core.c | grep -q 'ida_free(&hci_index_ida' 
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
#define HCI_COMMAND_PKT 1
#define HCI_COMMAND_HDR_SIZE 3
#define HCI_EV_CMD_STATUS 0x0f
#define HCI_OP_NOP 0
#define HCI_OP_RESET 0x0c03
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
struct hci_dev { int iso, clone, jfp, old; u16 user_sent[8]; u8 user_sent_count; };
#define HCI_QUIRK_BROKEN_READ_VOICE_SETTING 0
#define HCI_QUIRK_BROKEN_LL_PRIVACY 1
#define HCI_QUIRK_LE_SCAN_HALF 2
#define hci_test_quirk(d, q) ((q) == 2 ? (d)->old : (q) ? (d)->jfp : (d)->clone)
#define HCI_OP_LE_SET_SCAN_PARAM 0x200b
#define le16_to_cpu(v) (v)
#define cpu_to_le16(v) (v)
struct hci_cp_le_set_scan_param { u8 type; u16 interval, window; u8 own_address_type, filter_policy; } __attribute__((packed));
struct sk_buff { u8 *data; unsigned len; int type; };
#define hci_skb_pkt_type(s) ((s)->type)
#define iso_capable(d) ((d)->iso)
#define bt_dev_info(d, ...) ((void)(d))
#define bt_dev_warn(d, ...) ((void)(d))
#define skb_trim(s, n) ((s)->len = (n))
static void put_unaligned_le16(u16 v, u8 *p) { p[0] = v; p[1] = v >> 8; }
static unsigned get_unaligned_le16(const u8 *p) { return p[0] | p[1] << 8; }
C
awk '/^static u8 \*hci_user_channel_answer/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^static void hci_user_channel_no_iso/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^static void hci_user_channel_csr_clone/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^static void hci_user_channel_ll_privacy/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^static void hci_user_channel_scan_half/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^#define HCI_OP_HOST_NUM_COMP_PKTS/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
awk '/^static void hci_user_channel_unasked/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_core.c
cat <<'C'
static int fails;
/* the first setup and a reset from user space (hci_sysfs.c): setup and wanted are flags, busy: power_on runs or waits; ends: the setup ends while we look */
static int hci_missed_index;
#define atomic_set(p, v) (*(p) = (v))
struct sdev { int id, gone, sleeps, signal, setup, wanted, busy, ends, announced, reset_done, power_on; void (*reset)(struct sdev *); };
#define HCI_SETUP 0
#define HCI_RESET_WANTED 1
#define HCI_UNREGISTER 2
#define hci_dev_test_flag(d, f) ((f) == HCI_SETUP ? (d)->setup : (f) == HCI_UNREGISTER ? (d)->gone : (d)->wanted)
#define hci_dev_set_flag(d, f) ((d)->wanted = 1)
#define hci_dev_clear_flag(d, f) ((d)->wanted = 0)
static int test_and_clear(struct sdev *d) { int w = d->wanted; d->wanted = 0; return w; }
#define hci_dev_test_and_clear_flag(d, f) test_and_clear(d)
static struct sdev *cur;
static int work_busy(int *w) { (void)w; if (cur->ends) { cur->busy = 0; cur->setup = 0; } return cur->busy; }
static void mgmt_index_removed(struct sdev *d) { if (!d->announced) d->announced = 1; }
static void hci_announce_soon(struct sdev *d) { if (d->announced == 1) d->announced = 2; }	/* 2: gone, then back */
#define hci_dev sdev
#define bool int
#define true 1
#define false 0
#include "reset.c"
#define ENODEV 19
#define ERESTARTSYS 512
/* the setup ends after d->sleeps naps; d->signal: something interrupts the nap; gone 2: the controller goes meanwhile */
static int msleep_interruptible(int ms) { if (cur->signal) return ms; if (cur->gone == 2) cur->gone = 1; if (!--cur->sleeps) cur->busy = cur->setup = 0; return 0; }
#include "wait.c"
static int waits(int setup, int busy, int sleeps, int sig, int gone) { struct sdev d = { .setup = setup, .busy = busy, .sleeps = sleeps, .signal = sig, .gone = gone }; cur = &d; int r = hci_sock_wait_setup(&d); return r ? r : d.setup; }
static void failed(struct hci_dev *hdev) {
#include "failed.c"
}
#undef hci_dev
static void did(struct sdev *d) { d->reset_done++; }
/* put off, announced, noted as three digits */
static int rst(int setup, int busy, int ends) { struct sdev d = { .setup = setup, .busy = busy, .ends = ends }; cur = &d; int r = hci_reset_put_off(&d); return r * 100 + d.announced * 10 + d.wanted; }
static int fail(int setup, int wanted, int has) { struct sdev d = { .setup = setup, .wanted = wanted, .reset = has ? did : 0 }; failed(&d); return d.reset_done * 10 + d.wanted; }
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
/* the window that a scan with this interval and window gets, in units of 0.625 ms; -1: something else changed */
static int scan(int old, unsigned op, unsigned interval, unsigned window, unsigned len)
{
	u8 b[10] = { op, op >> 8, 7, 1, interval, interval >> 8, window, window >> 8, 1, 2 }, o[10];
	struct hci_dev d = { .old = old };
	struct sk_buff s = { b, len, 1 };

	memcpy(o, b, sizeof(b));
	hci_user_channel_scan_half(&d, &s);
	o[6] = b[6]; o[7] = b[7];
	return memcmp(o, b, sizeof(b)) ? -1 : b[6] | b[7] << 8;
}
static struct hci_dev ud;
static void sent(unsigned op) { u8 b[3] = { op, op >> 8, 0 }; struct sk_buff s = { b, 3, 1 }; hci_user_channel_sent(&ud, &s); }
/* an answer to op, 0x0e complete or 0x0f status, with 5 free slots: 0 = untouched, 1 = the empty answer with the same free slots, -1 = anything else */
static int answ(int type, u8 ev, unsigned op, unsigned len)
{
	u8 c[12] = { ev, 10, 5, op, op >> 8, 0, 9, 9, 9, 9, 9, 9 }, st[6] = { ev, 4, 0, 5, op, op >> 8 };
	u8 *b = ev == 0x0f ? st : c, o[12];
	size_t n = ev == 0x0f ? sizeof(st) : sizeof(c);
	struct sk_buff s = { b, len ? len : n, type };
	unsigned before = s.len;

	memcpy(o, b, n);
	hci_user_channel_unasked(&ud, &s);
	if (!memcmp(o, b, n)) return s.len == before ? 0 : -1;
	if (ev == 0x0f) return s.len == 6 && b[1] == 4 && b[2] == 0 && b[3] == 5 && !b[4] && !b[5] ? 1 : -1;
	return s.len == 5 && b[1] == 3 && b[2] == 5 && !b[3] && !b[4] ? 1 : -1;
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
	t("LE scan, old Intel chip: a scan without a pause gets half", scan(1, 0x200b, 0x60, 0x60, 10), 0x30);
	t("LE scan, old Intel chip: one with pauses stays", scan(1, 0x200b, 0x140, 0x11, 10), 0x11);
	t("LE scan, old Intel chip: long interval", scan(1, 0x200b, 0x2000, 0x2000, 10), 0x1000);
	t("LE scan, old Intel chip: the shortest interval stays, its window cannot be halved", scan(1, 0x200b, 4, 4, 10), 4);
	t("LE scan, any other chip: untouched", scan(0, 0x200b, 0x60, 0x60, 10), 0x60);
	t("LE scan, another command: untouched", scan(1, 0x200d, 0x60, 0x60, 10), 0x60);
	t("LE scan, one byte too short: untouched", scan(1, 0x200b, 0x60, 0x60, 9), 0x60);
	t("reset: a controller in use is reset", rst(0, 0, 0), 0);
	t("reset during the first setup: put off, announced, noted", rst(1, 1, 0), 121);
	t("reset: done when an earlier setup had failed", rst(1, 0, 0), 0);
	t("reset: the setup ends well just then: put off and announced", rst(1, 1, 1), 121);
	t("the setup fails: the noted reset is done, once", fail(1, 1, 1), 10);
	t("the setup fails, nobody asked for a reset", fail(1, 0, 1), 0);
	t("a later start fails: an old note does nothing", fail(0, 1, 1), 1);
	t("the setup fails, a controller without a reset", fail(1, 1, 0), 0);
	t("open: a controller that is ready", waits(0, 0, 0, 0, 0), 0);
	t("open during the first setup: waits for its end", waits(1, 1, 70, 0, 0), 0);
	t("open: the setup has failed: no wait, busy", waits(1, 0, 0, 0, 0), 1);
	t("open: a setup that never ends: busy after 10 s", waits(1, 1, 100000, 0, 0), 1);
	t("open: deep sleep in between: starts anew", waits(1, 1, 70, 1, 0), -512);
	t("open: the controller goes meanwhile", waits(1, 1, 70, 0, 2) == -19 || 0, 1);
	sent(0x0c03); t("answers: the one waited for stays", answ(4, 0x0e, 0x0c03, 0), 0);
	sent(0x2005); t("answers: LE Set Random Address, the first", answ(4, 0x0e, 0x2005, 0), 0);
	sent(0x0c52); t("answers: the second becomes empty, another command is on its way", answ(4, 0x0e, 0x2005, 0), 1);
	t("answers: that other command still gets its own", answ(4, 0x0e, 0x0c52, 0), 0);
	t("answers: nothing is waited for: empty", answ(4, 0x0e, 0x0c52, 0), 1);
	sent(0x0405); t("answers: a status counts as the answer", answ(4, 0x0f, 0x0405, 0), 0);
	t("answers: a second status becomes empty", answ(4, 0x0f, 0x0405, 0), 1);
	sent(0x1009); sent(0x1009); t("answers: the same command sent twice, 1", answ(4, 0x0e, 0x1009, 0), 0);
	t("answers: the same command sent twice, 2", answ(4, 0x0e, 0x1009, 0), 0);
	sent(0x1001); sent(0x1003); t("answers: in another order, 1", answ(4, 0x0e, 0x1003, 0), 0);
	t("answers: in another order, 2", answ(4, 0x0e, 0x1001, 0), 0);
	t("answers: an empty one stays", answ(4, 0x0e, 0, 0), 0);
	t("answers: another event stays", answ(4, 0x3e, 0x2005, 0), 0);
	t("answers: ACL data stays", answ(2, 0x0e, 0x2005, 0), 0);
	t("answers: too short to tell: untouched", answ(4, 0x0e, 0x2005, 4), 0);
	sent(0x0c35); t("answers: a command without an answer is not waited for", ud.user_sent_count, 0);
	for (int i = 0; i < 300; i++) sent(0x2005);
	t("answers: too many to remember: nothing is touched", answ(4, 0x0e, 0x1234, 0), 0);
	sent(0x0c03); t("answers: a reset starts anew", answ(4, 0x0e, 0x2005, 0), 1);
	t("answers: and is waited for itself", answ(4, 0x0e, 0x0c03, 0), 0);
	return fails != 0;
}
C
} > t.c
awk '/^static bool hci_reset_put_off/{on=1} on; on&&/^}/{exit}' net/bluetooth/hci_sysfs.c > reset.c
grep -A5 "dessert: the setup failed, now the reset" net/bluetooth/hci_core.c | sed 1d | sed '/^\t\t}/q' > failed.c; [ -s failed.c ]
CC=$(command -v gcc || command -v cc || ls /build/inputs/clang-*/bin/clang | head -1)
$CC -Wall -o t t.c && ./t
EOF
echo BT_FIXES_TEST_PASS
