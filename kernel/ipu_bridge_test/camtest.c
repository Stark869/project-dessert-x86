// SPDX-License-Identifier: GPL-2.0
/*
 * QEMU test only (run_hp1012_rear_qemu.py): an I2C bus for the ACPI device DSRT0001 with a fake TPS68470 (0x4d), a rear OV8858 (0x10), its lens
 * (0x0c) and a front OV5670 (0x36). The OV8858 answers only while the PMIC registers say it has every rail at the right voltage, its clock, and
 * reset and powerdown released, so the real drivers must do the whole power-up. silent=1: it never answers.
 * run_torch_qemu.py: ledf=1 makes WLEDSTAT (0x29) report an LED fault (LEDF) while WLEDCTL (0x36) drives LED1; state counts WLEDCTL writes.
 * run_tps68470_sleep_qemu.py: forget=1 makes the PMIC lose its registers in S3, as the real one does.
 */
#include <linux/acpi.h>
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/syscore_ops.h>

static bool silent;
module_param(silent, bool, 0444);
static bool ledf;
module_param(ledf, bool, 0444);

static bool forget;
module_param(forget, bool, 0444);

static struct i2c_adapter adap;
static u8 pmic[256];
static int answered, refused, wledctl_writes;

static bool rear_powered(void)
{
	return (pmic[0x47] & 1) && pmic[0x41] == 109 &&	/* ANA 2.8152 V */
	       (pmic[0x48] & 1) && pmic[0x42] == 12 &&	/* CORE 1.2 V */
	       (pmic[0x43] & 3) == 3 && pmic[0x40] == 52 &&	/* VSIO 1.8006 V */
	       pmic[0x3f] == 52 &&			/* VIO 1.8006 V */
	       (pmic[0x0d] & 1) &&			/* PLL */
	       (pmic[0x22] & 5) == 5;			/* SGPO: GPIO 7 and 9 high */
}

static int pmic_xfer(struct i2c_msg *m, int n)
{
	u8 reg = m[0].buf[0];
	bool was = rear_powered();

	if (m[0].len > 1) {
		if (reg == 0x50)
			memset(pmic, 0, sizeof(pmic));
		else if (pmic[reg] != m[0].buf[1])
			pr_info("camtest: pmic %02x=%02x\n", reg, m[0].buf[1]);
		pmic[reg] = m[0].buf[1];
		if (rear_powered() != was)
			pr_info("camtest: rear sensor %s\n", was ? "off" : "has all it needs");
		wledctl_writes += reg == 0x36;
	}
	if (n > 1)
		m[1].buf[0] = reg == 0xff ? 0x21 :
			      reg == 0x29 && ledf && (pmic[0x36] & 0x0c) == 0x04 ? pmic[reg] | 0x20 : pmic[reg];
	return n;
}

static int sensor_xfer(struct i2c_msg *m, int n, u32 id)
{
	u16 reg = m[0].buf[0] << 8 | m[0].buf[1];
	int i;

	for (i = 0; n > 1 && i < m[1].len; i++)
		m[1].buf[i] = reg == 0x300a ? id >> (8 * (m[1].len - 1 - i)) : reg == 0x302a ? 0xb2 : 0;
	return n;
}

static int xfer(struct i2c_adapter *a, struct i2c_msg *m, int n)
{
	switch (m[0].addr) {
	case 0x4d:
		return pmic_xfer(m, n);
	case 0x36:
		return sensor_xfer(m, n, 0x5670);
	case 0x10:
	case 0x0c:
		if (silent || !rear_powered()) {
			refused++;
			return -ENXIO;
		}
		answered++;
		return m[0].addr == 0x10 ? sensor_xfer(m, n, 0x8858) : n;
	}
	return -ENXIO;
}

static u32 func(struct i2c_adapter *a)
{
	return I2C_FUNC_I2C | I2C_FUNC_SMBUS_EMUL;
}

static const struct i2c_algorithm algo = { .master_xfer = xfer, .functionality = func };

static int state_get(char *buf, const struct kernel_param *kp)
{
	return sysfs_emit(buf, "answered=%d refused=%d powered=%d ana=%u core=%u sio=%u vcm=%u aux=%u/%u gpdo=%02x sgpo=%02x wledctl=%02x wledctl_writes=%d\n", answered, refused,
			  rear_powered(), pmic[0x47], pmic[0x48], pmic[0x43], pmic[0x44], pmic[0x45], pmic[0x46], pmic[0x27], pmic[0x22], pmic[0x36], wledctl_writes);
}
static const struct kernel_param_ops state_ops = { .get = state_get };
module_param_cb(state, &state_ops, NULL, 0444);

static void woken(void)
{
	memset(pmic, 0, sizeof(pmic));
	pr_info("camtest: pmic lost its registers\n");
}
static struct syscore_ops sleep_ops = { .resume = woken };

static int __init camtest_init(void)
{
	struct acpi_device *adev = acpi_dev_get_first_match_dev("DSRT0001", NULL, -1);

	if (!adev)
		return -ENODEV;
	adap.owner = THIS_MODULE;
	adap.algo = &algo;
	strscpy(adap.name, "camtest");
	adap.dev.parent = acpi_get_first_physical_node(adev);
	ACPI_COMPANION_SET(&adap.dev, adev);
	if (forget)
		register_syscore_ops(&sleep_ops);
	return i2c_add_adapter(&adap);
}
module_init(camtest_init);
MODULE_DESCRIPTION("Camera PMIC and sensors QEMU test");
MODULE_LICENSE("GPL");
