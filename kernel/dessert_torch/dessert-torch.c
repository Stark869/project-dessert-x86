// SPDX-License-Identifier: GPL-2.0
/*
 * dessert-torch: the camera flash LED of a TPS68470 camera PMIC as a torch (LED class device "white:torch").
 *
 * The HP Elite x2 1012 G2's rear camera flash hangs off the WLED driver of its TPS68470 (i2c-INT3472:05, CLDB board design
 * 0x50 "CRD-G2"). Linux has drivers for that chip's clock, regulators and GPIOs, not for its WLED. What this module writes
 * is what HP's own Windows driver writes (iactrllogic64.sys of SoftPaq SP95479, tps68470::TPS68470::TorchOn, read
 * statically; HANDOFF.md 2026-12-21). Register names as in TI's datasheet SLVSCJ1B, section 8.5:
 *   0x29 WLEDSTAT    <- 0x01 (ENTMON: LED fault monitor on)
 *   0x2C WLEDMAXRER  <- 0, 0x2D WLEDMAXT <- 6, 0x2E WLEDMAXAF <- 0, 0x2F WLEDMAXF <- 0
 *                       torch limited to 6 x 32.5 mA = 195 mA, flash / red-eye / focus assist to 0 mA
 *   0x34 WLEDC1, 0x35 WLEDC2 <- level (32.5 mA steps; HP never writes more than 8, the WLEDMAXT cap of 6 still applies)
 *   0x36 WLEDCTL     <- 0x40 | DISLED of the unused LED | 0x05 (EN, MODE torch), then the same | 0x20 (START)
 * and, every 5 s while on, WLEDCTL again: torch mode has a fixed 13 s watchdog. Off: WLEDCTL <- 0.
 * These are HP's built-in defaults, which its driver uses unless CLDB version is 1; this tablet's CLDB is version 0.
 *
 * Which of the chip's two LED sinks the flash is on is a request parameter in HP's driver. led=1 (default) uses LED1 like
 * HP's first LED id; led=0 tries LED1 and moves to LED2 once if WLEDSTAT reports an LED fault; 2 = LED2, 3 = both.
 *
 * The WLED boost runs from the PMIC's PLL by default (VWLEDCTL EN_PLL_CLK), which only runs while a camera streams.
 * intclk=1 (default) switches the boost to the chip's internal oscillator while the torch is on, and back when it is off
 * (the switch is not glitch free, so it is only done with the WLED disabled).
 *
 * Only a TPS68470 bound to int3472-tps68470 whose CLDB names board design 0x30 or 0x50 (the CRD-G boards HP's driver
 * knows) is used, and only on the models listed in dt_ids unless force=1.
 */
#include <linux/acpi.h>
#include <linux/delay.h>
#include <linux/dmi.h>
#include <linux/i2c.h>
#include <linux/leds.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/regmap.h>
#include <linux/slab.h>
#include <linux/workqueue.h>

#define REG_WLEDSTAT	0x29
#define REG_WLEDMAXRER	0x2C
#define REG_WLEDMAXT	0x2D
#define REG_WLEDMAXAF	0x2E
#define REG_WLEDMAXF	0x2F
#define REG_VWLEDCTL	0x31
#define REG_WLEDC1	0x34
#define REG_WLEDC2	0x35
#define REG_WLEDCTL	0x36

#define WLEDSTAT_ENTMON		BIT(0)
#define WLEDSTAT_LEDWARN	BIT(1)
#define WLEDSTAT_LEDHOT		BIT(2)
#define WLEDSTAT_TO		BIT(4)
#define WLEDSTAT_LEDF		BIT(5)
#define WLEDSTAT_TSD		BIT(6)
#define VWLEDCTL_EN_PLL_CLK	BIT(3)
#define WLEDCTL_MODE_TORCH	0x01
#define WLEDCTL_EN		BIT(2)
#define WLEDCTL_DISLED1		BIT(3)
#define WLEDCTL_DISLED2		BIT(4)
#define WLEDCTL_START		BIT(5)
#define WLEDCTL_TRIG		BIT(6)

#define TORCH_MAX	6	/* WLEDMAXT as HP sets it: 195 mA */
#define REFRESH_MS	5000	/* HP's refresh period; the chip's torch watchdog is 13 s */

static int led;
module_param(led, int, 0644);
MODULE_PARM_DESC(led, "LED sink: 1 = LED1 (default, HP's), 2 = LED2, 3 = both, 0 = LED1, LED2 if LED1 reports a fault");

static bool intclk = true;
module_param(intclk, bool, 0644);
MODULE_PARM_DESC(intclk, "run the WLED boost from the internal oscillator while on (default on; off = PMIC PLL, needs a streaming camera)");

static bool force;
module_param(force, bool, 0444);
MODULE_PARM_DESC(force, "use any CRD-G TPS68470, not only on the listed models");

static const struct dmi_system_id dt_ids[] = {
	{ .matches = { DMI_MATCH(DMI_SYS_VENDOR, "HP"), DMI_MATCH(DMI_PRODUCT_NAME, "HP Elite x2 1012 G2") } },
	{ }
};

static struct {
	struct device *pmic;
	struct module *pmic_owner;
	struct regmap *map;
	struct led_classdev cdev;
	struct delayed_work refresh;
	struct mutex lock;
	unsigned int ctl;	/* WLEDCTL value while on, 0 = off */
	unsigned int vwledctl;	/* VWLEDCTL before the torch went on */
	int sinks;		/* 1, 2, 3 as for led= */
	bool auto_tried;
} dt;

static int dt_sinks(void)
{
	if (led >= 1 && led <= 3)
		return led;
	return dt.sinks ? dt.sinks : 1;
}

static unsigned int dt_stat(void)
{
	unsigned int s = 0;

	regmap_read(dt.map, REG_WLEDSTAT, &s);
	return s;
}

static int dt_off(void)
{
	int ret;

	cancel_delayed_work(&dt.refresh);
	ret = regmap_write(dt.map, REG_WLEDCTL, 0);
	if (dt.ctl && intclk)
		regmap_write(dt.map, REG_VWLEDCTL, dt.vwledctl);
	dt.ctl = 0;
	return ret;
}

static int dt_on(unsigned int level)
{
	unsigned int ctl, s;
	int sinks, ret;

	ret = regmap_write(dt.map, REG_WLEDC1, level) ?: regmap_write(dt.map, REG_WLEDC2, level);
	if (ret || dt.ctl)	/* already on: only the current changes */
		return ret;

	/* Limits are only writable with the WLED disabled, as is the boost clock. */
	ret = regmap_write(dt.map, REG_WLEDSTAT, WLEDSTAT_ENTMON) ?:
	      regmap_write(dt.map, REG_WLEDMAXRER, 0) ?:
	      regmap_write(dt.map, REG_WLEDMAXT, TORCH_MAX) ?:
	      regmap_write(dt.map, REG_WLEDMAXF, 0) ?:
	      regmap_write(dt.map, REG_WLEDMAXAF, 0);
	if (ret)
		return ret;
	if (intclk) {
		ret = regmap_read(dt.map, REG_VWLEDCTL, &dt.vwledctl) ?:
		      regmap_write(dt.map, REG_VWLEDCTL, dt.vwledctl & ~VWLEDCTL_EN_PLL_CLK);
		if (ret)
			return ret;
	}

	sinks = dt_sinks();
	ctl = WLEDCTL_TRIG | WLEDCTL_EN | WLEDCTL_MODE_TORCH;
	if (!(sinks & 1))
		ctl |= WLEDCTL_DISLED1;
	if (!(sinks & 2))
		ctl |= WLEDCTL_DISLED2;
	ret = regmap_write(dt.map, REG_WLEDCTL, ctl) ?: regmap_write(dt.map, REG_WLEDCTL, ctl | WLEDCTL_START);
	if (ret)
		return ret;
	dt.ctl = ctl | WLEDCTL_START;

	msleep(20);
	s = dt_stat();
	dev_info(dt.pmic, "dessert-torch: on, level %u (%u.%u mA), LED%s, WLEDSTAT 0x%02x\n", level,
		 level * 325 / 10, level * 325 % 10, sinks == 3 ? "1+2" : sinks == 2 ? "2" : "1", s);
	if (s & (WLEDSTAT_LEDF | WLEDSTAT_TSD | WLEDSTAT_TO))
		dev_warn(dt.pmic, "dessert-torch: fault%s%s%s\n", s & WLEDSTAT_LEDF ? " LED (open/short)" : "",
			 s & WLEDSTAT_TSD ? " thermal" : "", s & WLEDSTAT_TO ? " timeout" : "");
	if ((s & WLEDSTAT_LEDF) && led == 0 && !dt.auto_tried) {
		dt.auto_tried = true;
		dt.sinks = sinks == 1 ? 2 : 1;
		dev_info(dt.pmic, "dessert-torch: trying LED%d\n", dt.sinks);
		dt_off();
		return dt_on(level);
	}
	schedule_delayed_work(&dt.refresh, msecs_to_jiffies(REFRESH_MS));
	return 0;
}

static void dt_refresh_fn(struct work_struct *work)
{
	mutex_lock(&dt.lock);
	if (dt.ctl) {
		regmap_write(dt.map, REG_WLEDCTL, dt.ctl);
		schedule_delayed_work(&dt.refresh, msecs_to_jiffies(REFRESH_MS));
	}
	mutex_unlock(&dt.lock);
}

static int dt_set(struct led_classdev *cdev, enum led_brightness b)
{
	int ret;

	mutex_lock(&dt.lock);
	ret = b ? dt_on(min_t(unsigned int, b, TORCH_MAX)) : dt_off();
	if (ret)
		dev_err(dt.pmic, "dessert-torch: set %u failed: %d\n", b, ret);
	mutex_unlock(&dt.lock);
	return ret;
}

static int dt_match(struct device *dev, const void *data)
{
	struct acpi_buffer buf = { ACPI_ALLOCATE_BUFFER, NULL };
	union acpi_object *obj;
	acpi_handle h = ACPI_HANDLE(dev);
	bool ok = false;

	if (!dev->driver || strcmp(dev->driver->name, "int3472-tps68470") || !h)
		return 0;
	if (ACPI_FAILURE(acpi_evaluate_object(h, "CLDB", NULL, &buf)))
		return 0;
	obj = buf.pointer;
	/* CLDB: version, control_logic_type (2 = TPS68470), control_logic_id, sensor_card_sku */
	if (obj && obj->type == ACPI_TYPE_BUFFER && obj->buffer.length >= 4)
		ok = obj->buffer.pointer[1] == 2 &&
		     (obj->buffer.pointer[3] == 0x30 || obj->buffer.pointer[3] == 0x50);
	kfree(buf.pointer);
	return ok;
}

static int __init dt_init(void)
{
	struct device *pmic;
	int ret;

	if (!force && !dmi_check_system(dt_ids))
		return -ENODEV;
	pmic = bus_find_device(&i2c_bus_type, NULL, NULL, dt_match);
	if (!pmic) {
		pr_info("dessert-torch: no CRD-G TPS68470 bound to int3472-tps68470\n");
		return -ENODEV;
	}
	dt.pmic = pmic;
	dt.pmic_owner = pmic->driver->owner;
	if (!try_module_get(dt.pmic_owner)) {	/* the regmap is the PMIC driver's */
		ret = -ENODEV;
		goto put;
	}
	dt.map = dev_get_regmap(pmic, NULL);
	if (!dt.map) {
		ret = -ENODEV;
		goto mod;
	}
	mutex_init(&dt.lock);
	INIT_DELAYED_WORK(&dt.refresh, dt_refresh_fn);
	regmap_write(dt.map, REG_WLEDCTL, 0);

	dt.cdev.name = "white:torch";
	dt.cdev.max_brightness = TORCH_MAX;
	dt.cdev.brightness_set_blocking = dt_set;
	dt.cdev.flags = LED_CORE_SUSPENDRESUME;
	ret = led_classdev_register(NULL, &dt.cdev);
	if (ret)
		goto mod;
	dev_info(pmic, "dessert-torch: white:torch on this PMIC's WLED, up to %d.%d mA, WLEDSTAT 0x%02x\n",
		 TORCH_MAX * 325 / 10, TORCH_MAX * 325 % 10, dt_stat());
	return 0;
mod:
	module_put(dt.pmic_owner);
put:
	put_device(pmic);
	return ret;
}

static void __exit dt_exit(void)
{
	led_classdev_unregister(&dt.cdev);
	mutex_lock(&dt.lock);
	dt_off();
	mutex_unlock(&dt.lock);
	cancel_delayed_work_sync(&dt.refresh);
	module_put(dt.pmic_owner);
	put_device(dt.pmic);
}

module_init(dt_init);
module_exit(dt_exit);
MODULE_DESCRIPTION("Camera flash LED of a TPS68470 (CRD-G boards) as a torch");
MODULE_LICENSE("GPL");
