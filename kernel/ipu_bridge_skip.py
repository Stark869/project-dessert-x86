#!/usr/bin/env python3
"""ipu-bridge: leave out sensors that can never start on a given laptop, so the others work.

  ipu_bridge_skip.py /build/src

The IPU3 receiver (ipu3-cio2) creates its video nodes only when every sensor ipu-bridge connected has shown up. A sensor whose PMIC has
no board data never does, and takes the working cameras down with it.

HP Elite x2 1012 G2 (report of 2026-12-18, HANDOFF): the front OV5670 (INT3479) is powered by the discrete controller INT3472:02 and
probes; the rear OV8858 (INT3477) and the IR OV7251 (INT347E) wait for the TPS68470 INT3472:05, whose rail voltages and GPIOs for this
model are unknown. Drop the entry here when that board data exists.

A script with one-line anchors, so it applies whatever sensor entries the other laptops' patches add. Idempotent."""
import os
import sys

TABLE = '''/* Dessert: sensors that cannot start on a model (their PMIC has no board data); the CSI-2 receiver would wait for them forever. */
static const char * const hp_elite_x2_1012_g2_skip[] = { "INT3477", "INT347E", NULL };

static const struct dmi_system_id ipu_bridge_skip_sensors[] = {
	{
		.ident = "HP Elite x2 1012 G2",
		.matches = {
			DMI_EXACT_MATCH(DMI_SYS_VENDOR, "HP"),
			DMI_EXACT_MATCH(DMI_PRODUCT_NAME, "HP Elite x2 1012 G2"),
		},
		.driver_data = (void *)hp_elite_x2_1012_g2_skip,
	},
	{}
};

static bool ipu_bridge_skip_sensor(const char *hid)
{
	const struct dmi_system_id *id = dmi_first_match(ipu_bridge_skip_sensors);
	const char * const *s;

	if (!id)
		return false;
	for (s = id->driver_data; *s; s++)
		if (!strcmp(*s, hid))
			return true;
	return false;
}

'''
A_TABLE = 'static const struct ipu_property_names prop_names = {\n'
A_FUNC = 'static int ipu_bridge_connect_sensor('
A_LOOP = '''	for_each_acpi_dev_match(adev, cfg->hid, NULL, -1) {
		if (!ACPI_PTR(adev->status.enabled))
			continue;

'''
CHECK = '''		if (ipu_bridge_skip_sensor(cfg->hid)) {
			dev_info(bridge->dev, "Skipping sensor %s: no power data for it on this model\\n",
				 acpi_dev_name(adev));
			continue;
		}

'''


def patch(s):
    if 'ipu_bridge_skip_sensor' in s:
        return s
    assert s.count(A_TABLE) == 1, 'ipu-bridge: prop_names anchor'
    assert s.count(A_FUNC) == 1, 'ipu-bridge: connect_sensor anchor'
    head, body = s.split(A_FUNC)
    assert body.count(A_LOOP) == 1, 'ipu-bridge: sensor loop anchor'
    return head.replace(A_TABLE, TABLE + A_TABLE) + A_FUNC + body.replace(A_LOOP, A_LOOP + CHECK)


if __name__ == '__main__':
    p = os.path.join(sys.argv[1], 'drivers/media/pci/intel/ipu-bridge.c')
    old = open(p).read()
    new = patch(old)
    if new != old:
        open(p, 'w').write(new)
    print('ipu-bridge: sensor skip list ' + ('applied' if new != old else 'already present'))
