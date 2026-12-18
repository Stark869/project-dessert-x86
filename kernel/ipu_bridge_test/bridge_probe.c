// SPDX-License-Identifier: GPL-2.0
/* QEMU test only: hands ipu-bridge a stand-in receiver device, so its sensor list runs without IPU3 hardware (run_bridge_qemu.py). */
#include <linux/acpi.h>
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/property.h>
#include <media/ipu-bridge.h>

static struct platform_device *pdev;
static u8 next_link;

static int parse(struct acpi_device *adev, struct ipu_sensor *sensor)
{
	sensor->link = next_link++;
	sensor->lanes = 2;
	sensor->mclkspeed = 19200000;
	return 0;
}

static int __init bridge_probe_init(void)
{
	struct fwnode_handle *ep = NULL;
	int ret, n = 0;

	pdev = platform_device_register_simple("bridge-probe", -1, NULL, 0);
	if (IS_ERR(pdev))
		return PTR_ERR(pdev);
	ret = ipu_bridge_init(&pdev->dev, parse);
	while ((ep = fwnode_graph_get_next_endpoint(dev_fwnode(&pdev->dev), ep)))
		n++;
	pr_info("bridge_probe: init=%d endpoints=%d\n", ret, n);
	return 0;
}
module_init(bridge_probe_init);
MODULE_DESCRIPTION("ipu-bridge QEMU test");
MODULE_LICENSE("GPL");
MODULE_IMPORT_NS("INTEL_IPU_BRIDGE");
