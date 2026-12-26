#!/usr/bin/env python3
"""HP Elite x2 1012 G2: power the rear OV8858, without risking the front camera.

  hp1012_rear_camera.py /build/src        (after the dell5290_camera patches and ipu_bridge_skip.py)

The rear OV8858 (INT3477) hangs on the TPS68470 INT3472:05. HP's Windows driver (SP95479, HANDOFF 2026-12-18) gives its rails and, for the
board designs CRD-G (sensor_card_sku 0x30) and CRD-G2 (0x50), its pins: GPIO 9 = reset, 7 = powerdown. The design is only known at boot, from
the CLDB buffer of the PMIC, so:

  int3472-tps68470  prints CLDB; board data for this model, used only with control_logic_type 2 and card 0x30/0x50
  ipu-bridge        connects INT3477 only under the same condition and when its SSDB is sane (a port of its own, 2 or 4 lanes); else it is
                    left out as before. INT347E (IR) stays out.
  ipu3-cio2         on this model a sensor is usable as soon as it is bound: a rear sensor that never answers no longer takes the front down

Off switch: the module parameter rear=0 of ipu_bridge and intel_skl_int3472_tps68470 (CAMERA_REAR=0 in dessert.cfg). Idempotent."""
import os
import sys

BOARD = 'drivers/platform/x86/intel/int3472/tps68470_board_data.c'
BOARD_H = 'drivers/platform/x86/intel/int3472/tps68470.h'
PMIC = 'drivers/platform/x86/intel/int3472/tps68470.c'
BRIDGE = 'drivers/media/pci/intel/ipu-bridge.c'
CIO2 = 'drivers/media/pci/intel/ipu3/ipu3-cio2.c'


def rail(name, uv, supply, dev='i2c-INT3477:00', ops=True):
    return f'''static struct regulator_consumer_supply hp_1012_g2_{name}_consumer_supplies[] = {{
	REGULATOR_SUPPLY("{supply}", "{dev}"),
}};

static const struct regulator_init_data hp_1012_g2_tps68470_{name}_reg_init_data = {{
	.constraints = {{
		.min_uV = {uv},
		.max_uV = {uv},
		.apply_uV = 1,
''' + ('''		.valid_ops_mask = REGULATOR_CHANGE_STATUS,
''' if ops else '''		.always_on = 1,
''') + f'''	}},
	.num_consumer_supplies = ARRAY_SIZE(hp_1012_g2_{name}_consumer_supplies),
	.consumer_supplies = hp_1012_g2_{name}_consumer_supplies,
}};

'''


DATA = '''/*
 * HP Elite x2 1012 G2, rear OV8858 only (the front OV5670 has a discrete controller). Voltages from HP's ov8858.sys (1.2 / 2.8 / 1.8 /
 * 2.8 / 1.8 V; the LDO steps are 17.8 mV), pins from its iactrllogic64.sys for the CRD-G and CRD-G2 designs.
 */
static const struct tps68470_clk_consumer hp_1012_g2_clk_consumers[] = {
	{ .consumer_dev_name = "i2c-INT3477:00" },
};

''' + rail('core', 1200000, 'dvdd') + rail('ana', 2815200, 'avdd') + rail('vcm', 2815200, 'vcc', 'i2c-INT3477:00-VCM') + \
    rail('vio', 1800600, 'dovdd', ops=False) + rail('vsio', 1800600, 'vsio') + '''static const struct tps68470_regulator_platform_data hp_1012_g2_tps68470_pdata = {
	.reg_init_data = {
		[TPS68470_CORE] = &hp_1012_g2_tps68470_core_reg_init_data,
		[TPS68470_ANA]  = &hp_1012_g2_tps68470_ana_reg_init_data,
		[TPS68470_VCM]  = &hp_1012_g2_tps68470_vcm_reg_init_data,
		[TPS68470_VIO]  = &hp_1012_g2_tps68470_vio_reg_init_data,
		[TPS68470_VSIO] = &hp_1012_g2_tps68470_vsio_reg_init_data,
	},
};

static struct gpiod_lookup_table hp_1012_g2_int3477_gpios = {
	.dev_id = "i2c-INT3477:00",
	.table = {
		GPIO_LOOKUP("tps68470-gpio", 9, "reset", GPIO_ACTIVE_LOW),
		GPIO_LOOKUP("tps68470-gpio", 7, "powerdown", GPIO_ACTIVE_LOW),
		{ }
	}
};

static const struct int3472_tps68470_board_data hp_1012_g2_tps68470_board_data = {
	.dev_name = "i2c-INT3472:05",
	.tps68470_regulator_pdata = &hp_1012_g2_tps68470_pdata,
	.crd_g_only = true,
	.n_clk_consumers = ARRAY_SIZE(hp_1012_g2_clk_consumers),
	.clk_consumers = hp_1012_g2_clk_consumers,
	.n_gpiod_lookups = 1,
	.tps68470_gpio_lookup_tables = {
		&hp_1012_g2_int3477_gpios,
	},
};

'''
A_DMI = 'static const struct dmi_system_id int3472_tps68470_board_data_table[] = {\n'
DMI = '''	{
		.matches = {
			DMI_EXACT_MATCH(DMI_SYS_VENDOR, "HP"),
			DMI_EXACT_MATCH(DMI_PRODUCT_NAME, "HP Elite x2 1012 G2"),
		},
		.driver_data = (void *)&hp_1012_g2_tps68470_board_data,
	},
'''
A_H = '	const struct tps68470_regulator_platform_data *tps68470_regulator_pdata;\n'
H = '''	/* Use this data only when CLDB names a CRD-G (0x30) or CRD-G2 (0x50) board: other designs wire the pins differently. */
	bool crd_g_only;
'''

A_TYPE_FN = '/** skl_int3472_tps68470_calc_type: Check what platform a device is designed for\n'
PMIC_FN = '''static bool rear = true;
module_param(rear, bool, 0444);
MODULE_PARM_DESC(rear, "Power the rear camera of the HP Elite x2 1012 G2 (default: 1)");

static bool skl_int3472_tps68470_board_ok(struct device *dev, const struct int3472_tps68470_board_data *board_data)
{
	struct int3472_cldb cldb = { 0 };

	if (!board_data->crd_g_only)
		return true;
	if (!rear) {
		dev_info(dev, "Rear camera switched off (rear=0)\\n");
		return false;
	}
	if (skl_int3472_fill_cldb(ACPI_COMPANION(dev), &cldb))
		return false;
	if (cldb.sensor_card_sku == 0x30 || cldb.sensor_card_sku == 0x50)
		return true;
	dev_info(dev, "Board design 0x%02x is not CRD-G/CRD-G2: rear camera not powered\\n", cldb.sensor_card_sku);
	return false;
}

'''
A_CLDB = '''	if (ret)
		return DESIGNED_FOR_CHROMEOS;

	if (cldb.control_logic_type != 2)
'''
CLDB_LOG = '''	if (ret)
		return DESIGNED_FOR_CHROMEOS;

	acpi_handle_info(adev->handle, "CLDB %*ph\\n", (int)sizeof(cldb), &cldb);

	if (cldb.control_logic_type != 2)
'''
A_USE = '''		board_data = int3472_tps68470_get_board_data(dev_name(&client->dev));
		if (!board_data)
			return dev_err_probe('''
USE = '''		board_data = int3472_tps68470_get_board_data(dev_name(&client->dev));
		if (board_data && !skl_int3472_tps68470_board_ok(&client->dev, board_data))
			return -ENODEV;
		if (!board_data)
			return dev_err_probe('''

A_INC = '#include <linux/dmi.h>\n'
A_CONNECT = 'static int ipu_bridge_connect_sensor('
BRIDGE_FN = '''static bool rear = true;
module_param(rear, bool, 0444);
MODULE_PARM_DESC(rear, "Connect the rear camera of the HP Elite x2 1012 G2 (default: 1)");

/*
 * HP Elite x2 1012 G2: may the rear OV8858 be connected? Only with the board data of int3472-tps68470 in use (same test there), and only with
 * a CSI-2 port of its own: the bridge gives up on every sensor when two claim the same one.
 */
static bool ipu_bridge_hp1012_rear_ok(struct ipu_bridge *bridge, struct acpi_device *adev)
{
	struct int3472_cldb cldb = {};
	struct ipu_sensor_ssdb ssdb = {}, front = {};
	struct acpi_device *dev = NULL;
	bool pmic = false, clash = false;

	if (!rear || strcmp(acpi_dev_name(adev), "INT3477:00"))
		return false;

	for_each_acpi_dev_match(dev, "INT3472", NULL, -1)
		if (!strcmp(acpi_dev_name(dev), "INT3472:05"))
			pmic = !ipu_bridge_read_acpi_buffer(dev, "CLDB", &cldb, sizeof(cldb));
	if (!pmic || ipu_bridge_read_acpi_buffer(adev, "SSDB", &ssdb, sizeof(ssdb)))
		return false;

	for_each_acpi_dev_match(dev, "INT3479", NULL, -1)
		if (dev->status.enabled && !ipu_bridge_read_acpi_buffer(dev, "SSDB", &front, sizeof(front)) &&
		    front.link == ssdb.link)
			clash = true;

	dev_info(bridge->dev, "Rear camera %s: board design 0x%02x/0x%02x, port %u%s, %u lanes, clock %u, lens %u\\n",
		 acpi_dev_name(adev), cldb.control_logic_type, cldb.sensor_card_sku, ssdb.link, clash ? " (the front's!)" : "",
		 ssdb.lanes, ssdb.mclkspeed, ssdb.vcmtype);

	return cldb.control_logic_type == 2 && (cldb.sensor_card_sku == 0x30 || cldb.sensor_card_sku == 0x50) &&
	       !clash && ssdb.link < IPU_MAX_PORTS && (ssdb.lanes == 2 || ssdb.lanes == 4);
}

'''
A_SKIP = '		if (ipu_bridge_skip_sensor(cfg->hid)) {\n'
SKIP = '''		if (ipu_bridge_skip_sensor(cfg->hid) &&
		    (strcmp(cfg->hid, "INT3477") || !ipu_bridge_hp1012_rear_ok(bridge, adev))) {
'''

A_CIO2_INC = '#include <linux/delay.h>\n'
A_BOUND_FN = 'static int cio2_notifier_bound(struct v4l2_async_notifier *notifier,\n'
CIO2_DMI = '''/* Dessert: models where one sensor may stay silent. A bound sensor is made usable at once there, not when all have shown up. */
static const struct dmi_system_id cio2_partial_models[] = {
	{
		.matches = {
			DMI_EXACT_MATCH(DMI_SYS_VENDOR, "HP"),
			DMI_EXACT_MATCH(DMI_PRODUCT_NAME, "HP Elite x2 1012 G2"),
		},
	},
	{}
};

'''
A_BOUND_END = '''	q->csi_rx_base = cio2->base + CIO2_REG_PIPE_BASE(q->csi2.port);

	return 0;
}

/* The .unbind callback */
'''
BOUND_END = '''	q->csi_rx_base = cio2->base + CIO2_REG_PIPE_BASE(q->csi2.port);

	if (dmi_check_system(cio2_partial_models)) {
		/* .complete() repeats both for every sensor; they skip what exists */
		ret = v4l2_create_fwnode_links_to_pad(sd, &q->subdev_pads[CIO2_PAD_SINK], 0);
		if (!ret)
			ret = v4l2_device_register_subdev_nodes(&cio2->v4l2_dev);
		if (ret) {
			q->sensor = NULL;
			return ret;
		}
	}

	return 0;
}

/* The .unbind callback */
'''


def insert(s, anchor, text, before=True):
    assert s.count(anchor) == 1, 'anchor (%d times): %s' % (s.count(anchor), anchor.strip().splitlines()[0])
    return s.replace(anchor, text + anchor if before else anchor + text)


def swap(s, old, new):
    assert s.count(old) == 1, 'anchor (%d times): %s' % (s.count(old), old.strip().splitlines()[0])
    return s.replace(old, new)


def patch_board(s):
    # Each half on its own: camera_7320.py used to delete the data of an already patched tree and leave the DMI entry.
    if BOARD_MARK not in s:
        s = insert(s, A_DMI, DATA)
    return s if DMI in s else insert(s, A_DMI, DMI, before=False)


def patch_board_h(s):
    return insert(s, A_H, H, before=False)


def patch_pmic(s):
    return swap(swap(insert(s, A_TYPE_FN, PMIC_FN), A_CLDB, CLDB_LOG), A_USE, USE)


def patch_bridge(s):
    s = insert(s, A_INC, '#include <linux/moduleparam.h>\n#include <linux/platform_data/x86/int3472.h>\n', before=False)
    return swap(insert(s, A_CONNECT, BRIDGE_FN), A_SKIP, SKIP)


def patch_cio2(s):
    s = insert(s, A_CIO2_INC, '#include <linux/dmi.h>\n', before=False)
    return swap(insert(s, A_BOUND_FN, CIO2_DMI), A_BOUND_END, BOUND_END)


BOARD_MARK = 'board_data hp_1012_g2_tps68470_board_data = {'
FILES = [(BOARD, patch_board, BOARD_MARK), (BOARD_H, patch_board_h, 'crd_g_only'),
         (PMIC, patch_pmic, 'skl_int3472_tps68470_board_ok'), (BRIDGE, patch_bridge, 'ipu_bridge_hp1012_rear_ok'),
         (CIO2, patch_cio2, 'cio2_partial_models')]

if __name__ == '__main__':
    todo = []
    for path, fn, mark in FILES:  # check every anchor before writing anything
        p = os.path.join(sys.argv[1], path)
        s = open(p).read()
        if mark not in s:
            todo.append((p, fn(s)))
    for p, s in todo:
        open(p, 'w').write(s)
    print('HP Elite x2 1012 G2 rear camera: ' + (f'{len(todo)} files patched' if todo else 'already present'))
