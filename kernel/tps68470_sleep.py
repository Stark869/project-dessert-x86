#!/usr/bin/env python3
"""tps68470_sleep.py KERNEL_TREE -- cameras behind a TPS68470 power chip work after deep sleep, on every tablet that has one.

In deep sleep (S3) the chip loses its registers. The kernel's drivers for its voltages, clock and pins write a register only when something
changes, so after waking the rails have the wrong voltage and the clock divides by nothing: the camera does not answer. The Latitude 5290
2-in-1 has a list of values of its own (dell5290_camera/0902-0905). For all others the driver now notes what is in the chip just before sleep,
and if something else is there after waking writes it back: voltages and dividers first, then pins and rails, the clock's switch last.
Errors are only reported: a camera must not keep a computer from sleeping. Runs after hp1012_rear_camera.py. Test: run_tps68470_sleep_qemu.py
"""
import pathlib
import sys

FILE = 'drivers/platform/x86/intel/int3472/tps68470.c'
CODE = r'''/* dessert: kernel/tps68470_sleep.py */
static const u8 tps68470_kept_regs[] = {
	TPS68470_REG_VCMVAL, TPS68470_REG_VAUX1VAL, TPS68470_REG_VAUX2VAL, TPS68470_REG_VIOVAL,
	TPS68470_REG_VSIOVAL, TPS68470_REG_VAVAL, TPS68470_REG_VDVAL,
	TPS68470_REG_POSTDIV2, TPS68470_REG_BOOSTDIV, TPS68470_REG_BUCKDIV, TPS68470_REG_PLLSWR,
	TPS68470_REG_XTALDIV, TPS68470_REG_PLLDIV, TPS68470_REG_POSTDIV, TPS68470_REG_CLKCFG2,
	TPS68470_REG_GPDO, TPS68470_REG_SGPO,
	TPS68470_REG_GPCTL0A, TPS68470_REG_GPCTL0B, TPS68470_REG_GPCTL1A, TPS68470_REG_GPCTL1B,
	TPS68470_REG_GPCTL2A, TPS68470_REG_GPCTL2B, TPS68470_REG_GPCTL3A, TPS68470_REG_GPCTL3B,
	TPS68470_REG_GPCTL4A, TPS68470_REG_GPCTL4B, TPS68470_REG_GPCTL5A, TPS68470_REG_GPCTL5B,
	TPS68470_REG_GPCTL6A, TPS68470_REG_GPCTL6B,
	TPS68470_REG_S_I2C_CTL, TPS68470_REG_VCMCTL, TPS68470_REG_VAUX1CTL, TPS68470_REG_VAUX2CTL,
	TPS68470_REG_VACTL, TPS68470_REG_VDCTL,
	TPS68470_REG_CLKCFG1, TPS68470_REG_PLLCTL,	/* the clock goes last */
};

struct tps68470_kept {
	bool valid;
	u8 val[ARRAY_SIZE(tps68470_kept_regs)];
};

static void tps68470_kept_release(struct device *dev, void *res)
{
}

static int tps68470_keep_init(struct device *dev)
{
	struct tps68470_kept *kept;

	if (dmi_check_system(dell5290_gnvs_dmi))	/* has values of its own */
		return 0;
	kept = devres_alloc(tps68470_kept_release, sizeof(*kept), GFP_KERNEL);
	if (!kept)
		return -ENOMEM;
	devres_add(dev, kept);
	return 0;
}

/* After every driver that uses the chip has gone to sleep, before the I2C bus does. */
static int tps68470_keep(struct device *dev)
{
	struct tps68470_kept *kept = devres_find(dev, tps68470_kept_release, NULL, NULL);
	struct regmap *regmap = i2c_get_clientdata(to_i2c_client(dev));
	unsigned int val;
	int i, ret;

	if (!kept)
		return 0;
	kept->valid = false;
	for (i = 0; i < ARRAY_SIZE(tps68470_kept_regs); i++) {
		ret = regmap_read(regmap, tps68470_kept_regs[i], &val);
		if (ret) {
			dev_warn(dev, "register 0x%02x cannot be read before sleep: %d\n", tps68470_kept_regs[i], ret);
			return 0;
		}
		kept->val[i] = val;
	}
	kept->valid = true;
	return 0;
}

static int tps68470_bring_back(struct device *dev)
{
	struct tps68470_kept *kept = devres_find(dev, tps68470_kept_release, NULL, NULL);
	struct regmap *regmap = i2c_get_clientdata(to_i2c_client(dev));
	int i, ret = 0, lost = 0;
	unsigned int val;

	if (!kept || !kept->valid)
		return 0;
	kept->valid = false;
	for (i = 0; i < ARRAY_SIZE(tps68470_kept_regs) && !ret; i++) {
		ret = regmap_read(regmap, tps68470_kept_regs[i], &val);
		if (!ret && val != kept->val[i])
			lost++;
	}
	if (!ret && !lost)
		return 0;
	for (i = 0, ret = 0; i < ARRAY_SIZE(tps68470_kept_regs) && !ret; i++)
		ret = regmap_write(regmap, tps68470_kept_regs[i], kept->val[i]);
	if (ret)
		dev_warn(dev, "register 0x%02x cannot be written after sleep: %d\n", tps68470_kept_regs[i - 1], ret);
	else
		dev_info(dev, "%d registers were lost in sleep and are back\n", lost);
	return 0;
}

static const struct dev_pm_ops skl_int3472_tps68470_pm_ops = {
	.suspend_late = tps68470_keep,
	.resume_early = tps68470_bring_back,
	.freeze_late = tps68470_keep,
	.thaw_early = tps68470_bring_back,
	.restore_early = tps68470_bring_back,
'''


def main():
    path = pathlib.Path(sys.argv[1]) / FILE
    text = path.read_text()
    changes = [('static const struct dev_pm_ops skl_int3472_tps68470_pm_ops = {\n', CODE),
               ('		dev_err(&client->dev, "TPS68470 init error %d\\n", ret);\n		return ret;\n	}\n',
                '		dev_err(&client->dev, "TPS68470 init error %d\\n", ret);\n		return ret;\n	}\n'
                '	ret = tps68470_keep_init(&client->dev);	/* dessert: kernel/tps68470_sleep.py */\n	if (ret)\n		return ret;\n')]
    for old, new in changes:
        if text.count(old) != 1:
            sys.exit(f'tps68470_sleep: {FILE}: found {text.count(old)} times instead of once:\n{old}')
        text = text.replace(old, new)
    # the probe function is above this code
    text = text.replace('static int skl_int3472_tps68470_probe(struct i2c_client *client)\n{',
                        'static int tps68470_keep_init(struct device *dev);\n\nstatic int skl_int3472_tps68470_probe(struct i2c_client *client)\n{', 1)
    path.write_text(text)
    print('tps68470_sleep: applied')


main()
