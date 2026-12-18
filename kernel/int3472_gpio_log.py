#!/usr/bin/env python3
"""int3472_gpio_log.py /build/src -- int3472-discrete prints each camera power GPIO (role, pin, polarity, raw _DSM value) at probe.

Upstream has the line as dev_dbg, and this kernel has no DYNAMIC_DEBUG, so a report never showed how a laptop powers its camera (HP Elite x2
1012 G2, 2026-12-18: the sensor streams but its picture is black). Runs after surface/apply.sh. Idempotent."""
import os
import sys

OLD = '''	dev_dbg(int3472->dev, "%s %s pin %d active-%s\\n", con_id,
		agpio->resource_source.string_ptr, agpio->pin_table[0],
		str_high_low(gpio_flags == GPIO_ACTIVE_HIGH));
'''
NEW = '''	dev_info(int3472->dev, "%s GPIO for %s: %s pin %d active-%s (_DSM 0x%08llx)\\n", con_id,
		 int3472->sensor_name, agpio->resource_source.string_ptr, agpio->pin_table[0],
		 str_high_low(gpio_flags == GPIO_ACTIVE_HIGH), obj->integer.value);
'''


def patch(s):
    if NEW in s:
        return s
    assert s.count(OLD) == 1, 'int3472 discrete: GPIO debug line anchor'
    return s.replace(OLD, NEW)


if __name__ == '__main__':
    p = os.path.join(sys.argv[1], 'drivers/platform/x86/intel/int3472/discrete.c')
    old = open(p).read()
    new = patch(old)
    if new != old:
        open(p, 'w').write(new)
    print('int3472: camera power GPIO log ' + ('applied' if new != old else 'already present'))
