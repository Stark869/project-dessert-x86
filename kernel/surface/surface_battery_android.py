#!/usr/bin/env python3
"""surface_battery_android.py FILE -- teach drivers/power/supply/surface_battery.c what Android asks of a battery.

A Surface battery counts in mW and mWh. Android wants its health, the current in uA and the charge in uAh: divide by the voltage. The current
is negative while the battery is being used, as in Android's other drivers. A battery that counts in mA itself only gets the health.
"""
import re
import sys

NEW = '''/* SPWR_ANDROID: what Android asks for and the battery does not say. 1: not one of these questions. */
static int spwr_android_property(struct spwr_battery_device *bat, enum power_supply_property psp,
				 union power_supply_propval *val)
{
	u32 millivolt = get_unaligned_le32(&bat->bix.design_voltage);
	u32 now = get_unaligned_le32(&bat->bst.present_voltage);
	u32 amount;	/* in mW or mWh */
	int sign = 1;

	if (psp == POWER_SUPPLY_PROP_HEALTH) {
		val->intval = POWER_SUPPLY_HEALTH_GOOD;
		return 0;
	}
	if (get_unaligned_le32(&bat->bix.power_unit) != SAM_BATTERY_POWER_UNIT_mW)
		return 1;

	switch (psp) {
	case POWER_SUPPLY_PROP_CURRENT_NOW:
		amount = get_unaligned_le32(&bat->bst.present_rate);
		if (now && now != SPWR_BATTERY_VALUE_UNKNOWN)
			millivolt = now;
		if (get_unaligned_le32(&bat->bst.state) & SAM_BATTERY_STATE_DISCHARGING)
			sign = -1;
		break;
	case POWER_SUPPLY_PROP_CHARGE_NOW:
		amount = get_unaligned_le32(&bat->bst.remaining_cap);
		break;
	case POWER_SUPPLY_PROP_CHARGE_FULL:
		amount = get_unaligned_le32(&bat->bix.last_full_charge_cap);
		break;
	case POWER_SUPPLY_PROP_CHARGE_FULL_DESIGN:
		amount = get_unaligned_le32(&bat->bix.design_cap);
		break;
	default:
		return 1;
	}
	if (amount == SPWR_BATTERY_VALUE_UNKNOWN || !millivolt || millivolt == SPWR_BATTERY_VALUE_UNKNOWN)
		return -ENODATA;

	val->intval = sign * (int)div_u64(mul_u32_u32(amount, 1000000), millivolt);
	return 0;
}

'''
path = sys.argv[1]
text = open(path).read()
if 'SPWR_ANDROID' in text:
    sys.exit(print('surface_battery.c: already done'))


def change(pattern, new, times=1):
    global text
    text, count = re.subn(pattern, lambda found: found.expand(new), text, flags=re.M)
    if count != times:
        sys.exit(f'{path}: found {count} times instead of {times}: {pattern}')


change(r'^(#include <linux/kernel\.h>\n)', r'\1#include <linux/math64.h>\n')
change(r'^(\tPOWER_SUPPLY_PROP_)STATUS,\n', r'\g<0>\1HEALTH,\n', times=2)
change(r'^(\tPOWER_SUPPLY_PROP_)ENERGY_NOW,\n', r'\g<0>' + ''.join(rf'\1{name},\n' for name in ('CURRENT_NOW', 'CHARGE_FULL_DESIGN', 'CHARGE_FULL', 'CHARGE_NOW')))
change(r'^static int spwr_battery_get_property\(', NEW.replace('\\', r'\\') + r'\g<0>')
change(r'^\tswitch \(psp\) \{\n(?=\tcase POWER_SUPPLY_PROP_STATUS:\n\t\tval->intval = spwr)', '''\tstatus = spwr_android_property(bat, psp, val);
\tif (status <= 0)
\t\tgoto out;
\tstatus = 0;

\\g<0>''')
open(path, 'w').write(text)
print('surface_battery.c: health, current and charge for Android')
