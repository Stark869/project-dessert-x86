// SPDX-License-Identifier: GPL-2.0
/* A DisplayPort MST hub in software, for kernel/stable/0022 (run_mst_retry_qemu.py). It drops the first `silent` LINK_ADDRESS requests, as the
 * WD19TBS of report bb527efb did while it started, then answers with one input port. Prints "MSTSIM t=<ms> ..." lines. Not shipped. */
#include <linux/delay.h>
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/workqueue.h>
#include <drm/display/drm_dp_helper.h>
#include <drm/display/drm_dp_mst_helper.h>
#include <drm/drm_atomic_helper.h>
#include <drm/drm_drv.h>
#include <drm/drm_managed.h>
#include <drm/drm_mode_config.h>

static int silent = 1;
module_param(silent, int, 0);
static int secs = 20;
module_param(secs, int, 0);
static int action;	/* after 5 s: 0 nothing, 1 unplug, 2 suspend for 8 s then resume, 3 destroy at once */
module_param(action, int, 0);

static struct drm_dp_aux aux;
static struct drm_dp_mst_topology_mgr mgr;
static struct platform_device *pdev;
static struct work_struct irq;
static u8 rep[64];
static int asked, answered;
static unsigned long t0;
#define say(f, ...) pr_info("MSTSIM t=%u " f "\n", jiffies_to_msecs(jiffies - t0), ##__VA_ARGS__)

static u8 crc(const u8 *d, int bits, int poly, int width)
{
	u32 r = 0;
	int i;

	for (i = 0; i < bits + width; i++) {
		r = r << 1 | (i < bits ? d[i / 8] >> (7 - i % 8) & 1 : 0);
		if (r & 1 << width)
			r ^= poly;
	}
	return r;
}

static void irq_work(struct work_struct *w)
{
	u8 esi[4] = { 1, DP_DOWN_REP_MSG_RDY }, ack[4] = {};
	bool handled;

	msleep(20);
	drm_dp_mst_hpd_irq_handle_event(&mgr, esi, ack, &handled);
	drm_dp_mst_hpd_irq_send_new_request(&mgr);
}

static void request(const u8 *b)
{
	u8 type = b[3] & 0x7f, body[32] = { type };
	int n = 1;

	if (type == DP_LINK_ADDRESS) {
		if (asked++ < silent) {
			say("asked %d: silent", asked);
			return;
		}
		say("asked %d: answers", asked);
		answered = 1;
		memset(body + 1, 0x5a, 16);
		body[17] = 1;			/* one port: */
		body[18] = 0x80 | 1 << 4;	/* the input, a source */
		body[19] = 0xc0;
		n = 20;
	}
	body[n] = crc(body, n * 8, 0x1d5, 8);
	rep[0] = 0x10;
	rep[1] = n + 1;
	rep[2] = 0xc0 | (b[2] & 0x10);
	rep[2] |= crc(rep, 20, 0x13, 4);
	memcpy(rep + 3, body, n + 1);
	schedule_work(&irq);
}

static ssize_t transfer(struct drm_dp_aux *a, struct drm_dp_aux_msg *m)
{
	u8 *b = m->buffer;

	m->reply = DP_AUX_NATIVE_REPLY_ACK;
	if ((m->request & ~DP_AUX_I2C_MOT) == DP_AUX_NATIVE_READ) {
		int i;

		for (i = 0; i < m->size; i++) {
			unsigned int r = m->address + i;

			b[i] = r == 0 ? 0x12 : r == 1 ? 0x14 : r == 2 ? 0xc4 : r == DP_MSTM_CAP ? 1 :
			       r == DP_PAYLOAD_TABLE_UPDATE_STATUS ? 3 : r >= DP_GUID && r < DP_GUID + 16 ? 0x5a :
			       r >= DP_SIDEBAND_MSG_DOWN_REP_BASE && r < DP_SIDEBAND_MSG_DOWN_REP_BASE + sizeof(rep) ?
			       rep[r - DP_SIDEBAND_MSG_DOWN_REP_BASE] : 0;
		}
	} else if (m->address == DP_SIDEBAND_MSG_DOWN_REQ_BASE) {
		request(b);
	}
	return m->size;
}

static struct drm_connector *no_connector(struct drm_dp_mst_topology_mgr *m, struct drm_dp_mst_port *p, const char *path)
{
	return NULL;
}
static const struct drm_dp_mst_topology_cbs cbs = { .add_connector = no_connector };
static const struct drm_mode_config_funcs mcf = { .atomic_check = drm_atomic_helper_check, .atomic_commit = drm_atomic_helper_commit };
static const struct drm_driver drv = { .driver_features = DRIVER_MODESET | DRIVER_ATOMIC, .name = "mstsim", .desc = "mstsim", .major = 1 };

static int __init sim_init(void)
{
	struct drm_device *dev;
	int i;

	t0 = jiffies;
	INIT_WORK(&irq, irq_work);
	pdev = platform_device_register_simple("mstsim", PLATFORM_DEVID_AUTO, NULL, 0);
	if (IS_ERR(pdev))
		return PTR_ERR(pdev);
	dev = drm_dev_alloc(&drv, &pdev->dev);
	if (IS_ERR(dev) || drmm_mode_config_init(dev))
		return -ENOMEM;
	dev->mode_config.funcs = &mcf;
	aux.name = "sim"; aux.transfer = transfer; aux.drm_dev = dev; aux.dev = &pdev->dev;
	drm_dp_aux_init(&aux);
	mgr.cbs = &cbs;
	if (drm_dp_mst_topology_mgr_init(&mgr, dev, &aux, 16, 3, 1))
		return -ENOMEM;
	say("plugged in, silent=%d action=%d set_mst=%d", silent, action, drm_dp_mst_topology_mgr_set_mst(&mgr, true));
	for (i = 0; i < secs; i++) {
		msleep(1000);
		if (i == 4 && action == 1)
			say("unplugged (%d)", drm_dp_mst_topology_mgr_set_mst(&mgr, false));
		if (i == 4 && action == 2) {
			drm_dp_mst_topology_mgr_suspend(&mgr);
			say("asleep, asked %d", asked);
			msleep(8000);
			say("resume, asked %d", asked);
			if (drm_dp_mst_topology_mgr_resume(&mgr, false))
				say("resume failed");
		}
		if (i == 4 && action == 3)
			break;
	}
	mutex_lock(&mgr.lock);
	i = mgr.mst_primary && !list_empty(&mgr.mst_primary->ports);
	mutex_unlock(&mgr.lock);
	drm_dp_mst_topology_mgr_destroy(&mgr);
	flush_work(&irq);
	say("RESULT silent=%d action=%d asked=%d answered=%d known=%d", silent, action, asked, answered, i);
	msleep(action == 3 ? 3000 : 100);	/* nothing may still run now */
	drm_dev_put(dev);
	platform_device_unregister(pdev);
	return 0;
}
module_init(sim_init);
MODULE_DESCRIPTION("simulated MST hub");
MODULE_LICENSE("GPL");
