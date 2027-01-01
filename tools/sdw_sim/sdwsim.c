// SPDX-License-Identifier: GPL-2.0
/*
 * Two TAS2783A amplifiers on a SoundWire bus that does not exist, for tools/qemu_amp_test.py. Written for Dessert.
 *
 * The bus is SoundWire link 1 of a PCI device that gets the OmniBook's subsystem id. Amplifier a has no SDCA description, amplifier d has one
 * with a table of first settings, the way ACPI gives it. Orders are written to /sys/module/sdwsim/parameters/do:
 *   attach      both answer on the bus          power     both lose their power (and all they were told) and come back
 *   cycle N     both leave and come back N times          fail 0|1  the amplifiers refuse the driver's first settings
 *   nack N      every Nth byte of program memory is refused once, with the whole transfer it is in (0: none)
 *   dead a|d|0  this amplifier is gone from now on (0: none), the other one comes back alone
 *   open        what starting a sound does: wakes each amplifier, and sets up the one that is gone. Prints how long it took
 *   crc A LEN   prints the CRC32 of a part of their memory, and of register A alone with LEN 1 the value
 */
#include <linux/acpi.h>
#include <linux/pm_runtime.h>
#include <linux/crc32.h>
#include <linux/module.h>
#include <linux/pci.h>
#include <linux/property.h>
#include <linux/soundwire/sdw.h>
#include <linux/soundwire/sdw_registers.h>
#include <linux/xarray.h>
#include <sound/sdca_function.h>
#include <sound/soc.h>
#include "bus.h"	/* the bus driver's own, copied here */

#define N 2
static const u8 uid[N] = { 0xa, 0xd };
static struct amp { struct xarray mem; int num, resets, ram; } amps[N];
static struct sdw_bus bus;
static struct pci_dev *pci;
static bool fail;
static unsigned int nack, nack_left;
static int dead = -1;

static u32 full(struct sdw_msg *m)
{
	return m->page ? (m->addr_page1 << 23) | (m->addr_page2 << 15) | (m->addr & 0x7fff) : m->addr;
}

static bool is_ram(unsigned long a)
{
	return a >= 0x800108 && a < 0x40000000 && !(a >= 0x807e80 && a <= 0x807eff);
}

static void forget(struct amp *a, bool all)
{
	unsigned long i;
	void *v;

	xa_for_each(&a->mem, i, v)
		if (all || !is_ram(i))
			xa_erase(&a->mem, i);
}

static enum sdw_command_response xfer(struct sdw_bus *b, struct sdw_msg *m)
{
	u32 addr = full(m);
	struct amp *a = NULL;
	int i, n;

	for (n = 0; n < N; n++)		/* number 0: the first one without a number wins */
		if (n != dead && amps[n].num == m->dev_num) {
			a = &amps[n];
			break;
		}
	if (!a)
		return SDW_CMD_IGNORED;

	if (m->flags == SDW_MSG_FLAG_READ && addr == SDW_SCP_DEVID_0) {
		const u8 id[6] = { 0x30 | uid[n], 0x01, 0x02, 0x00, 0x00, 0x01 };

		memcpy(m->buf, id, min_t(int, m->len, 6));
		return SDW_CMD_OK;
	}
	if (m->flags == SDW_MSG_FLAG_WRITE && addr == SDW_SCP_DEVNUMBER) {
		a->num = m->buf[0] & 0xf;
		return SDW_CMD_OK;
	}
	/* the first lines of tas2783_init_seq and of the table below */
	if (fail && m->flags == SDW_MSG_FLAG_WRITE && (addr == 0x800418 || addr == 0x800419))
		return SDW_CMD_IGNORED;

	if (nack && m->flags == SDW_MSG_FLAG_WRITE && addr >= 0xc60088 && addr < 0xc80000) {
		if (nack_left <= m->len) {
			nack_left = nack;
			return SDW_CMD_FAIL;
		}
		nack_left -= m->len;
	}

	for (i = 0; i < m->len; i++) {
		if (m->flags == SDW_MSG_FLAG_READ) {
			void *v = xa_load(&a->mem, addr + i);

			m->buf[i] = v ? xa_to_value(v) : 0;
		} else {
			if (addr + i == 0x800001 && m->buf[i] == 1) {
				a->resets++;
				forget(a, false);
				continue;
			}
			if (addr + i >= 0xc60088 && addr + i < 0xc80000)
				a->ram++;
			xa_store(&a->mem, addr + i, xa_mk_value(m->buf[i]), GFP_KERNEL);
		}
	}
	return SDW_CMD_OK;
}

static int no_params(struct sdw_bus *b, struct sdw_stream_runtime *s) { return 0; }
static const struct sdw_master_ops ops = { .xfer_msg = xfer };

static void status(bool there)
{
	enum sdw_slave_status st[SDW_MAX_DEVICES + 1] = {};
	int i;

	if (!there) {
		for (i = 0; i < N; i++)
			amps[i].num = 0;
		sdw_handle_slave_status(&bus, st);
		return;
	}
	st[0] = SDW_SLAVE_ATTACHED;
	sdw_handle_slave_status(&bus, st);
	st[0] = SDW_SLAVE_UNATTACHED;
	for (i = 0; i < N; i++)
		if (amps[i].num)
			st[amps[i].num] = SDW_SLAVE_ATTACHED;
	sdw_handle_slave_status(&bus, st);
}

static void start_sound(void)
{
	static struct snd_pcm_substream sound = { .stream = SNDRV_PCM_STREAM_PLAYBACK };
	struct sdw_slave *s;

	list_for_each_entry(s, &bus.slaves, node) {
		struct snd_soc_component *component = snd_soc_lookup_component(&s->dev, NULL);
		ktime_t begin = ktime_get();
		struct snd_soc_dai *dai;
		int woken, params = 0, freed = 0;

		woken = pm_runtime_resume_and_get(&s->dev);
		if (dead >= 0 && s->id.unique_id == uid[dead] && component)
			for_each_component_dais(component, dai) {
				/* an amplifier that is left out never looks at the sound itself */
				params = dai->driver->ops->hw_params(&sound, NULL, dai);
				if (!params)
					freed = dai->driver->ops->hw_free(&sound, dai);
			}
		pr_info("sdwsim: %x: open %s, result %d %d %d\n", s->id.unique_id,
			ktime_ms_delta(ktime_get(), begin) < 1000 ? "quick" : "slow", woken, params, freed);
		if (!woken)
			pm_runtime_put_sync_suspend(&s->dev);
	}
}

static int order(const char *val, const struct kernel_param *kp)
{
	unsigned int a, len, i, n;

	if (sysfs_streq(val, "attach")) {
		status(true);
	} else if (sysfs_streq(val, "power")) {
		status(false);
		for (n = 0; n < N; n++)
			forget(&amps[n], true);
		status(true);
	} else if (sscanf(val, "cycle %u", &n) == 1) {
		while (n--) {
			status(false);
			status(true);
		}
	} else if (sscanf(val, "fail %u", &n) == 1) {
		fail = n;
	} else if (sscanf(val, "nack %u", &n) == 1) {
		nack = nack_left = n;
	} else if (sscanf(val, "dead %x", &a) == 1) {
		dead = a == uid[0] ? 0 : a == uid[1] ? 1 : -1;
		sdw_clear_slave_status(&bus, SDW_UNATTACH_REQUEST_MASTER_RESET);
		for (n = 0; n < N; n++) {
			amps[n].num = 0;
			forget(&amps[n], true);
		}
		status(true);
	} else if (sysfs_streq(val, "open")) {
		start_sound();
	} else if (sscanf(val, "crc %x %u", &a, &len) == 2) {
		for (n = 0; n < N; n++) {
			u32 crc = ~0;
			u8 b = 0;

			for (i = 0; i < len; i++) {
				void *v = xa_load(&amps[n].mem, a + i);

				b = v ? xa_to_value(v) : 0;
				crc = crc32_le(crc, &b, 1);
			}
			pr_info("sdwsim: %x: %x+%u crc %08x last %02x\n", uid[n], a, len, ~crc, b);
		}
	} else {
		return -EINVAL;
	}
	for (n = 0; n < N; n++)
		pr_info("sdwsim: %x: number %d, %d resets, %d bytes to program memory\n", uid[n], amps[n].num, amps[n].resets, amps[n].ram);
	return 0;
}
static const struct kernel_param_ops order_ops = { .set = order };
module_param_cb(do, &order_ops, NULL, 0200);

/* address (little endian), value; one entity, because a function without any is refused */
static const u8 table[] = { 0x19, 0x04, 0x80, 0x00, 0x5a, 0x34, 0x00, 0x80, 0x00, 0x06, 0x08, 0x04, 0x41, 0x40, 0x02 };
static const u32 entities[] = { 1 };
static const struct property_entry function_props[] = {
	PROPERTY_ENTRY_U8_ARRAY("mipi-sdca-function-initialization-table", table),
	PROPERTY_ENTRY_U32_ARRAY("mipi-sdca-entity-id-list", entities),
	{}
};
static const struct property_entry entity_props[] = {
	PROPERTY_ENTRY_STRING("mipi-sdca-entity-label", "MU 1"),
	PROPERTY_ENTRY_U32("mipi-sdca-entity-type", 5),
	{}
};
static const struct software_node function_node = { .name = "sdwsim-function", .properties = function_props };
static const struct software_node entity_node = {
	.name = "mipi-sdca-entity-id-0x1-subproperties", .parent = &function_node, .properties = entity_props };
static const struct property_entry amp_props[] = { PROPERTY_ENTRY_U8("mipi-sdw-paging-supported", 1), {} };
static const struct software_node amp_node[N] = {
	{ .name = "sdwsim-a", .properties = amp_props }, { .name = "sdwsim-d", .properties = amp_props } };
static const struct software_node *nodes[] = { &function_node, &entity_node, &amp_node[0], &amp_node[1], NULL };

static int __init sim_init(void)
{
	struct acpi_device *adev;
	struct sdw_slave *s;
	acpi_handle h;
	int ret, n;

	ret = software_node_register_node_group(nodes);
	if (ret)
		return ret;
	pci = pci_get_device(PCI_ANY_ID, PCI_ANY_ID, NULL);
	if (!pci || ACPI_FAILURE(acpi_get_handle(NULL, "\\_SB", &h)))
		return -ENODEV;
	pci->subsystem_device = 0x8eb4;
	adev = acpi_fetch_acpi_dev(h);
	for (n = 0; n < N; n++)
		xa_init(&amps[n].mem);

	bus.link_id = 1;
	bus.ops = &ops;
	bus.compute_params = no_params;
	bus.prop.max_clk_freq = 9600000;
	bus.prop.mclk_freq = 19200000;
	ret = sdw_bus_master_add(&bus, &pci->dev, acpi_fwnode_handle(adev));
	if (ret)
		return ret;
	for (n = 0; n < N; n++) {
		struct sdw_slave_id id = { .sdw_version = 3, .mfg_id = 0x0102, .part_id = 0, .class_id = 1, .unique_id = uid[n] };

		ret = sdw_slave_add(&bus, &id, software_node_fwnode(&amp_node[n]));
		if (ret)
			return ret;
	}
	list_for_each_entry(s, &bus.slaves, node)
		if (s->id.unique_id == 0xd) {
			s->sdca_data.num_functions = 1;
			s->sdca_data.function[0].type = SDCA_FUNCTION_TYPE_SMART_AMP;
			s->sdca_data.function[0].name = "SmartAmp";
			s->sdca_data.function[0].adr = 1;
			s->sdca_data.function[0].node = software_node_fwnode(&function_node);
		}
	pr_info("sdwsim: ready\n");
	return 0;
}
module_init(sim_init);
MODULE_DESCRIPTION("Simulated TAS2783A amplifiers");
MODULE_LICENSE("GPL");
