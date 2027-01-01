// SPDX-License-Identifier: GPL-2.0
/* btsim: a pretend Bluetooth controller for tests in QEMU (tools/qemu_bt_sleep_test.py), never shipped. Its first setup takes setup_ms, as
 * a firmware download does. "echo 1 > /sys/module/btsim/parameters/replug" takes it away and brings it back new, as deep sleep does with an
 * Intel chip; a reset does the same. With mute=1 it no longer answers. Every command gets an answer that says success, mostly zeros, with the
 * features of an Intel 8265: enough for the kernel's setup, Google's HAL and Android's stack to be "on".
 */
#include <linux/delay.h>
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/unaligned.h>
#include <net/bluetooth/bluetooth.h>
#include <net/bluetooth/hci_core.h>

static struct hci_dev *cur;
static bool by_reset;
static struct platform_device *parent;	/* stays, as the USB port does */
static DEFINE_MUTEX(lock);
static int setup_ms = 1400;
module_param(setup_ms, int, 0644);
static int gone_ms = 80;	/* a USB port reset takes 50 to 200 ms; after deep sleep a chip is back at once */
module_param(gone_ms, int, 0644);
static int setup_fails;		/* so many setups fail */
module_param(setup_fails, int, 0644);
static bool mute;		/* the chip no longer answers, until it is taken away */
module_param(mute, bool, 0644);
static int answer_ms;		/* how long each answer takes */
module_param(answer_ms, int, 0644);
static int answers;		/* answers given so far */
module_param(answers, int, 0444);
static int resets;		/* resets that reached the chip */
module_param(resets, int, 0444);

static int sim_open(struct hci_dev *hdev) { return 0; }
static int sim_close(struct hci_dev *hdev) { return 0; }
static int sim_flush(struct hci_dev *hdev) { return 0; }

static int sim_setup(struct hci_dev *hdev)
{
	pr_info("btsim: %s setup begins\n", hdev->name);
	msleep(setup_ms);
	if (setup_fails > 0) {
		setup_fails--;
		pr_info("btsim: %s setup FAILS\n", hdev->name);
		return -EIO;
	}
	pr_info("btsim: %s setup done\n", hdev->name);
	return 0;
}

static int sim_send(struct hci_dev *hdev, struct sk_buff *skb)
{
	static const u8 addr[6] = { 0x11, 0x22, 0x33, 0x44, 0x55, 0x66 };
	static const u8 features[8] = { 0xbf, 0xfe, 0x0f, 0xfe, 0xdb, 0xff, 0x7b, 0x87 };	/* as Intel's 8265 */
	struct sk_buff *r;
	unsigned int n;
	u16 op;
	u8 *p;

	if (!mute && hci_skb_pkt_type(skb) == HCI_COMMAND_PKT && skb->len >= 3) {
		op = get_unaligned_le16(skb->data);
		r = bt_skb_alloc(260, GFP_KERNEL);
		if (!r)
			return -ENOMEM;
		switch (op) {	/* bytes after the status */
		case HCI_OP_READ_LOCAL_VERSION:
		case HCI_OP_READ_LOCAL_FEATURES:
		case HCI_OP_LE_READ_LOCAL_FEATURES:
		case HCI_OP_LE_READ_SUPPORTED_STATES: n = 8; break;
		case HCI_OP_READ_LOCAL_COMMANDS: n = 64; break;
		case HCI_OP_READ_LOCAL_EXT_FEATURES: n = 10; break;
		case HCI_OP_READ_BUFFER_SIZE: n = 7; break;
		case HCI_OP_READ_BD_ADDR: n = 6; break;
		case HCI_OP_LE_READ_BUFFER_SIZE: n = 3; break;
		case HCI_OP_RESET: n = 0; break;
		case HCI_OP_READ_LOCAL_NAME: n = 248; break;
		default: n = op >> 10 == 0x3f ? 0 : 64;
		}
		p = skb_put_zero(r, 2 + 4 + n);
		p[0] = HCI_EV_CMD_COMPLETE;
		p[1] = 4 + n;
		p[2] = 1;
		put_unaligned_le16(op, p + 3);
		if (op >> 10 == 0x3f)
			p[5] = 0x01;	/* a maker's own command: unknown */
		p += 6;		/* after the status */
		switch (op) {
		case HCI_OP_READ_LOCAL_VERSION: p[0] = p[3] = 0x0a; p[4] = 2; break;
		case HCI_OP_READ_LOCAL_FEATURES: memcpy(p, features, 8); break;
		case HCI_OP_READ_LOCAL_EXT_FEATURES: p[0] = skb->data[3]; p[1] = 2; if (!p[0]) memcpy(p + 2, features, 8); break;
		case HCI_OP_READ_BUFFER_SIZE: p[1] = 4; p[3] = 8; break;
		case HCI_OP_READ_BD_ADDR: memcpy(p, addr, 6); break;
		case HCI_OP_LE_READ_BUFFER_SIZE: p[0] = 251; p[2] = 8; break;
		case HCI_OP_READ_LOCAL_COMMANDS: p[14] = 0x28; p[25] = 0x07; break;	/* version, features, buffer size */
		}
		if (answer_ms)
			msleep(answer_ms);
		answers++;
		hci_skb_pkt_type(r) = HCI_EVENT_PKT;
		hci_recv_frame(hdev, r);
	}
	kfree_skb(skb);
	return 0;
}

static void replug_work(struct work_struct *w);
static DECLARE_WORK(work, replug_work);

static void sim_reset(struct hci_dev *hdev)
{
	resets++;
	by_reset = true;
	pr_info("btsim: %s is reset\n", hdev->name);
	schedule_work(&work);
}

static void add(void)
{
	struct hci_dev *hdev = hci_alloc_dev();

	if (!hdev)
		return;
	hdev->bus = HCI_USB;
	SET_HCIDEV_DEV(hdev, &parent->dev);
	hdev->open = sim_open;
	hdev->close = sim_close;
	hdev->flush = sim_flush;
	hdev->setup = sim_setup;
	hdev->send = sim_send;
	hdev->reset = sim_reset;
	if (hci_register_dev(hdev) < 0) {
		hci_free_dev(hdev);
		return;
	}
	pr_info("btsim: %s is there\n", hdev->name);
	cur = hdev;
}

static void take(void)
{
	if (!cur)
		return;
	pr_info("btsim: %s is taken away\n", cur->name);
	hci_unregister_dev(cur);
	hci_free_dev(cur);
	cur = NULL;
	mute = false;
}

static void replug_work(struct work_struct *w)
{
	mutex_lock(&lock);
	take();
	msleep(by_reset ? gone_ms : 5);
	by_reset = false;
	add();
	mutex_unlock(&lock);
}

static int replug_set(const char *val, const struct kernel_param *kp) { schedule_work(&work); return 0; }
static const struct kernel_param_ops replug_ops = { .set = replug_set };
module_param_cb(replug, &replug_ops, NULL, 0200);

static int __init sim_init(void)
{
	parent = platform_device_register_simple("btsim", -1, NULL, 0);
	if (IS_ERR(parent))
		return PTR_ERR(parent);
	schedule_work(&work);
	return 0;
}

static void __exit sim_exit(void)
{
	cancel_work_sync(&work);
	take();
	platform_device_unregister(parent);
}

module_init(sim_init);
module_exit(sim_exit);
MODULE_DESCRIPTION("pretend Bluetooth controller for tests");
MODULE_LICENSE("GPL");
