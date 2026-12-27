#!/usr/bin/env python3
"""ipu-bridge sensor entries for the Surface Pro 8/9 cameras (gbOS86 PR #158): OV5693 front, OV13858 rear.
A script, not a patch hunk, so it applies whatever other laptops' entries (Latitude 5290 INT3477, ...) sit nearby."""
import sys
p = sys.argv[1]; s = open(p).read()
if 'IPU_SENSOR_CONFIG("OVTID858"' not in s:
    a = 'static const struct ipu_sensor_config ipu_supported_sensors[] = {\n'
    assert s.count(a) == 1, 'ipu-bridge sensor table anchor'
    s = s.replace(a, a + '\t/* Omnivision OV5693 - Surface Pro 8/9 front */\n\tIPU_SENSOR_CONFIG("OVTI5693", 1, 419200000),\n'
                  '\t/* Omnivision OV13858 - Surface Pro 8/9 rear */\n\tIPU_SENSOR_CONFIG("OVTID858", 1, 540000000),\n')
    open(p, 'w').write(s)
print('surface: ipu-bridge OVTI5693/OVTID858 entries')
