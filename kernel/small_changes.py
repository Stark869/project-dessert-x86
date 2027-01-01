#!/usr/bin/env python3
"""small_changes.py KERNEL_TREE -- Dessert's changes to the kernel that are only a few lines each.

Every change names the code it replaces. If that code is not there exactly once, the script stops: the kernel changed, and somebody has
to look whether the change is still needed. Expects an unpatched tree (kernel/patch_tree.sh makes one). Bigger changes are patches or
scripts of their own; patch_tree.sh has the whole list.
"""
import pathlib
import shutil
import sys

HERE = pathlib.Path(__file__).resolve().parent
TREE = None


def replace(path, *pairs):
    """Replace each old text by its new one. A pair ('after', anchor, text) inserts behind the anchor, 'before' in front of it."""
    file = TREE / path
    text = file.read_text()
    for pair in pairs:
        if pair[0] == 'after':
            old, new = pair[1], pair[1] + pair[2]
        elif pair[0] == 'before':
            old, new = pair[1], pair[2] + pair[1]
        else:
            old, new = pair
        if text.count(old) != 1:
            sys.exit(f'small_changes: {path}: found {text.count(old)} times instead of once:\n{old}')
        text = text.replace(old, new)
    file.write_text(text)


# ---- screen ----

def i915():
    """Google's drm_hwcomposer is written for the xe driver of its own laptop; these make i915 get along with it."""
    display = 'drivers/gpu/drm/i915/display/'

    # It refuses planes without a COLOR_PIPELINE property. Older graphics have no such pipeline: offer the one entry "bypass".
    replace(display + 'skl_universal_plane.c',
            ('after', '\tdrm_plane_create_zpos_immutable_property(&plane->base, plane_id);\n',
             '\tdrm_plane_create_color_pipeline_property(&plane->base, NULL, 0);	/* dessert: only "bypass" */\n'))
    replace(display + 'intel_cursor.c',
            ('after', '\tdrm_plane_create_zpos_immutable_property(&cursor->base, zpos);\n',
             '\tdrm_plane_create_color_pipeline_property(&cursor->base, NULL, 0);	/* dessert: only "bypass" */\n'))

    # It writes a curve meant for xe's LOG_GAMMA_LUT into GAMMA_LUT, which is linear: black turns grey. The properties stay, because it
    # expects them, but the hardware always gets a straight line. The price: no Night Light through the graphics chip.
    replace(display + 'intel_display.c',
            ('''	drm_property_replace_blob(&crtc_state->hw.degamma_lut,
				  crtc_state->uapi.degamma_lut);
	drm_property_replace_blob(&crtc_state->hw.gamma_lut,
				  crtc_state->uapi.gamma_lut);
	drm_property_replace_blob(&crtc_state->hw.ctm,
				  crtc_state->uapi.ctm);
''', '''	/* dessert: the colour curves Android sets are meant for another driver (kernel/small_changes.py) */
	drm_property_replace_blob(&crtc_state->hw.degamma_lut, NULL);
	drm_property_replace_blob(&crtc_state->hw.gamma_lut, NULL);
	drm_property_replace_blob(&crtc_state->hw.ctm, NULL);
'''))

    # It announces BT.2020 colours to the built-in screen while the picture is sRGB; a screen that believes it looks pale. Without the
    # property the screen is never told anything but the default. External screens keep it.
    # And a built-in screen always takes the full range 0-255: for TV-like modes i915 would choose 16-235 and lift black to grey.
    replace(display + 'intel_dp.c',
            ('\t\tintel_attach_dp_colorspace_property(&connector->base);\n',
             '\t\tif (!intel_dp_is_edp(intel_dp))	/* dessert: see kernel/small_changes.py */\n'
             '\t\t\tintel_attach_dp_colorspace_property(&connector->base);\n'),
            ('before', '	if (intel_conn_state->broadcast_rgb == INTEL_BROADCAST_RGB_AUTO) {\n		/*\n		 * See:\n		 * CEA-861-E',
             '	/* dessert: a built-in screen is always driven with the full range */\n'
             '	if (conn_state->connector->connector_type == DRM_MODE_CONNECTOR_eDP)\n'
             '		return false;\n\n'))


def color_depth():
    """COLOR_DEPTH of dessert.cfg: the most bits per colour a screen gets. For screens and adapters that announce 10 bits and then show nothing.

    Drivers offer this as the connector property "max bpc", but Google's closed drm_hwcomposer never sets it. So the limit is put into the state
    of a connector here, where every driver's mode change passes: usb/hook.sh writes it to /sys/module/drm/parameters/dessert_max_bpc before Android
    starts. Only while a mode change is allowed, because another depth needs one; the state keeps it afterwards. 0 = no limit.
    """
    replace('drivers/gpu/drm/drm_atomic.c',
            ('after', '#include <linux/export.h>\n', '#include <linux/moduleparam.h>\n'),
            ('before', 'static int drm_atomic_connector_check(struct drm_connector *connector,\n',
             '''/* dessert: kernel/small_changes.py, color_depth() */
static unsigned int dessert_max_bpc;
module_param(dessert_max_bpc, uint, 0600);
MODULE_PARM_DESC(dessert_max_bpc, "Most bits per colour for every screen (0 = as the driver decides)");

static void dessert_limit_bpc(struct drm_connector *connector, struct drm_connector_state *state)
{
	unsigned int limit = READ_ONCE(dessert_max_bpc);

	if (!limit || !state->state || !state->state->allow_modeset)
		return;
	/* never below what the driver takes: values[0] is the lower end of the property's range */
	limit = max_t(unsigned int, limit, connector->max_bpc_property->values[0]);
	if (state->max_requested_bpc > limit)
		state->max_requested_bpc = limit;
}

'''),
            ('''	if (connector->max_bpc_property)
		state->max_bpc = min(state->max_bpc, state->max_requested_bpc);
''', '''	if (connector->max_bpc_property) {
		dessert_limit_bpc(connector, state);
		state->max_bpc = min(state->max_bpc, state->max_requested_bpc);
	}
'''))


def ultrawide():
    """ULTRAWIDE_HDMI of dessert.cfg: 3440x1440 at 50 Hz for an ultrawide monitor on a slow HDMI output of Intel graphics.

    Until the 9th generation that output carries at most 300 MHz. 3440x1440 at 60 Hz needs 320, so the driver drops it, and monitors seldom
    offer a slower one: what is left is a 16:9 picture, stretched or with black bars. At 50 Hz it is 266 MHz. usb/hook.sh switches it on
    (/sys/module/i915 or xe/parameters/dessert_ultrawide) before Android asks for the modes. The new mode becomes the preferred one, which
    Android takes by itself. Nothing changes where the monitor's own 3440x1440 fits. tools/qemu_ultrawide_test.py tests ULTRAWIDE.
    """
    replace('drivers/gpu/drm/i915/display/intel_hdmi.c',
            ('after', '#include <linux/iopoll.h>\n', '#include <linux/moduleparam.h>\n'),
            ('before', 'static int intel_hdmi_get_modes(struct drm_connector *_connector)\n', ULTRAWIDE),
            ('''	return drm_edid_connector_add_modes(&connector->base);
''', '''	return drm_edid_connector_add_modes(&connector->base) +
		dessert_add_ultrawide(&connector->base,
				      hdmi_port_clock_limit(intel_attached_hdmi(connector), true, true));
'''))


ULTRAWIDE = '''/* dessert: kernel/small_changes.py, ultrawide() */
static bool dessert_ultrawide;
module_param(dessert_ultrawide, bool, 0600);
MODULE_PARM_DESC(dessert_ultrawide, "Offer 3440x1440 at 50 Hz to HDMI monitors when their own 3440x1440 is too fast for the output");

static int dessert_add_ultrawide(struct drm_connector *connector, int max_clock)
{
	struct drm_display_mode *mode, *wide;

	if (!READ_ONCE(dessert_ultrawide) || list_empty(&connector->probed_modes))
		return 0;
	list_for_each_entry(mode, &connector->probed_modes, head)
		if (mode->hdisplay == 3440 && mode->vdisplay == 1440 && mode->clock <= max_clock)
			return 0;

	wide = drm_cvt_mode(connector->dev, 3440, 1440, 50, true, false, false);
	if (!wide)
		return 0;
	if (wide->clock > max_clock) {
		drm_mode_destroy(connector->dev, wide);
		return 0;
	}
	list_for_each_entry(mode, &connector->probed_modes, head)
		mode->type &= ~DRM_MODE_TYPE_PREFERRED;
	wide->type = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED;
	drm_mode_probed_add(connector, wide);
	return 1;
}

'''


def amdgpu():
    """The same BT.2020 announcement on AMD (issue 39, Lenovo 83KG). Here the property stays and the built-in screen ignores it."""
    replace('drivers/gpu/drm/amd/display/amdgpu_dm/amdgpu_dm.c',
            ('''	enum dc_color_space color_space = COLOR_SPACE_SRGB;

	switch (connector_state->colorspace) {
''', '''	enum dc_color_space color_space = COLOR_SPACE_SRGB;
	/* dessert: Android sends sRGB to the built-in screen, whatever it announces (kernel/small_changes.py) */
	bool built_in = connector_state->connector &&
			connector_state->connector->connector_type == DRM_MODE_CONNECTOR_eDP;

	switch (built_in ? DRM_MODE_COLORIMETRY_DEFAULT : connector_state->colorspace) {
'''))


# ---- sound ----

def realtek():
    """Speaker pins the firmware of two laptops describes wrongly. 0x411111f0 means "nothing connected", 0x90170110 a built-in speaker."""
    replace('sound/hda/codecs/realtek/alc269.c',
            # HP ENVY 13-aq0xxx (codec 103c:85e2): only one of its two speaker pairs is declared (pin 0x17), 0x14 is not. The Spectre x360
            # has the same wiring, so its function does; the chained one keeps the light of the mute key. Matched by the codec's own id:
            # behind SOF the PCI id is that of the sound controller, which nobody has reported.
            ('after', '\tALC285_FIXUP_HP_SPECTRE_X360,\n', '\tALC285_FIXUP_HP_ENVY13_AQ,\n'),
            ('after', '''	[ALC285_FIXUP_HP_SPECTRE_X360] = {
		.type = HDA_FIXUP_FUNC,
		.v.func = alc285_fixup_hp_spectre_x360,
	},
''', '''	[ALC285_FIXUP_HP_ENVY13_AQ] = {		/* dessert: kernel/small_changes.py */
		.type = HDA_FIXUP_FUNC,
		.v.func = alc285_fixup_hp_spectre_x360,
		.chained = true,
		.chain_id = ALC269_FIXUP_HP_MUTE_LED,
	},
'''),
            ('after', '\tSND_PCI_QUIRK(0x103c, 0x85de, "HP Envy x360 13-ar0xxx", ALC285_FIXUP_HP_ENVY_X360),\n',
             '\tHDA_CODEC_QUIRK(0x103c, 0x85e2, "HP ENVY Laptop 13-aq0xxx", ALC285_FIXUP_HP_ENVY13_AQ),\n'),
            ('after', '\t{.id = ALC285_FIXUP_HP_SPECTRE_X360, .name = "alc285-hp-spectre-x360"},\n',
             '\t{.id = ALC285_FIXUP_HP_ENVY13_AQ, .name = "alc285-hp-envy13-aq"},\n'),
            # Infinix INBOOK X3 Slim (2782:0250): the speaker is on 0x1b, not 0x14. Upstream has this since July 2026
            # ("ALSA: hda/realtek: Add quirk for Infinix INBOOK X3 Slim"); drop it when the tree has it too.
            ('before', '\tALC269VB_FIXUP_CHUWI_COREBOOK_XPRO,\n\tALC255_', '\tALC269VB_FIXUP_INFINIX_INBOOK_X3_SLIM,\n'),
            ('before', '\t[ALC269VB_FIXUP_CHUWI_COREBOOK_XPRO] = {\n', '''	[ALC269VB_FIXUP_INFINIX_INBOOK_X3_SLIM] = {	/* dessert: kernel/small_changes.py */
		.type = HDA_FIXUP_PINS,
		.v.pins = (const struct hda_pintbl[]) {
			{ 0x14, 0x411111f0 },
			{ 0x1b, 0x90170110 },
			{ }
		},
	},
'''),
            ('after', '\tSND_PCI_QUIRK(0x2782, 0x0232, "CHUWI CoreBook XPro", ALC269VB_FIXUP_CHUWI_COREBOOK_XPRO),\n',
             '\tSND_PCI_QUIRK(0x2782, 0x0250, "Infinix INBOOK X3 Slim", ALC269VB_FIXUP_INFINIX_INBOOK_X3_SLIM),\n'))


def samsung_max98390():
    """Galaxy Book4 Pro, Pro 360, Ultra and Book5 Pro 360: four MAX98390 amplifiers next to an ALC298 codec. The driver is the patch in
    kernel/max98390; this is the part of the same pull request (thesofproject/linux 5616, Kevin Cuperus) that belongs in alc269.c."""
    models = ((0xca07, 'Samsung Galaxy Book4 Pro 14-inch (NP940XGK)'), (0xc890, 'Samsung Galaxy Book4 Pro 16 inch (NP960XGK)'),
              (0xc892, 'Samsung Galaxy Book4 Pro 360 (NP960QGK)'), (0xc1d8, 'Samsung Galaxy Book4 Ultra (NP960XGL)'),
              (0xc1da, 'Samsung Galaxy Book5 Pro 360 (NP960QHA)'))
    replace('sound/hda/codecs/realtek/alc269.c',
            ('before', 'static void alc287_fixup_legion_16achg6_speakers(struct hda_codec *cdc, const struct hda_fixup *fix,\n',
             """/* dessert: kernel/max98390 */
static void max98390_fixup_i2c_four(struct hda_codec *codec, const struct hda_fixup *fix, int action)
{
	comp_generic_fixup(codec, action, "i2c", "MAX98390", "-%s:00-max98390-hda.%d", 4);
}

"""),
            ('after', '\tALC298_FIXUP_SAMSUNG_AMP_V2_4_AMPS,\n', '\tALC298_FIXUP_SAMSUNG_MAX98390_4_AMPS,\n'),
            ('before', '\t[ALC298_FIXUP_SAMSUNG_HEADPHONE_VERY_QUIET] = {\n',
             '\t[ALC298_FIXUP_SAMSUNG_MAX98390_4_AMPS] = {\n\t\t.type = HDA_FIXUP_FUNC,\n\t\t.v.func = max98390_fixup_i2c_four\n\t},\n'),
            ('after', '\tSND_PCI_QUIRK(0x144d, 0xca06, "Samsung Galaxy Book3 360 (NP730QFG)", ALC298_FIXUP_SAMSUNG_HEADPHONE_VERY_QUIET),\n',
             ''.join(f'\tSND_PCI_QUIRK(0x144d, {ssid:#06x}, "{name}", ALC298_FIXUP_SAMSUNG_MAX98390_4_AMPS),\n' for ssid, name in models)),
            ('after', '\t{.id = ALC298_FIXUP_SAMSUNG_AMP_V2_4_AMPS, .name = "alc298-samsung-amp-v2-4-amps"},\n',
             '\t{.id = ALC298_FIXUP_SAMSUNG_MAX98390_4_AMPS, .name = "alc298-samsung-max98390-4-amps"},\n'))


def soundwire():
    """Surface Laptop 7 (Intel): its firmware lists two RT1320 amplifiers, but only one is there."""
    # Leave a listed chip out when it never answered. num_devs is what the caller sized its tables by, so it has to follow.
    replace('sound/soc/sdw_utils/soc_sdw_utils.c',
            ('before', 'int asoc_sdw_parse_sdw_endpoints(struct device *dev,\n', '''/* dessert: true for a chip the firmware lists that never showed up on the bus (kernel/small_changes.py) */
static bool asoc_sdw_never_attached(const char *codec_name)
{
	struct device *found = bus_find_device_by_name(&sdw_bus_type, NULL, codec_name);
	bool missing;

	if (!found)
		return false;
	/* a chip that is only gone for a moment, in a reset of its driver, was given a number before */
	missing = dev_to_sdw_dev(found)->status == SDW_SLAVE_UNATTACHED && !dev_to_sdw_dev(found)->dev_num_sticky;
	put_device(found);
	return missing;
}

'''),
            ('before', '''			ctx->ignore_internal_dmic |= codec_info->ignore_internal_dmic;

			if (codec_info->count_sidecar''', '''			codec_name = asoc_sdw_get_codec_name(dev, codec_info, adr_link, i);
			if (!codec_name)
				return -ENOMEM;
			if (asoc_sdw_never_attached(codec_name)) {
				dev_info(dev, "dessert: %s is listed by the firmware but not there, leaving it out\\n", codec_name);
				*num_devs -= adr_dev->num_endpoints;
				continue;
			}

'''))
    # The amplifiers' exit function can run twice for one card and then gives its references back twice. Upstream clears them as well.
    replace('sound/soc/sdw_utils/soc_sdw_rt_amp.c',
            ('after', '\t\tput_device(ctx->amp_dev1);\n', '\t\tctx->amp_dev1 = NULL;	/* dessert */\n'),
            ('after', '\t\tput_device(ctx->amp_dev2);\n', '\t\tctx->amp_dev2 = NULL;	/* dessert */\n'))


# ---- Surface ----

def surface():
    # Surface Laptop 7 (Intel): keyboard, battery and fan are behind the Surface Aggregator. The kernel knows this model's devices, but only
    # under the device tree name of the Snapdragon version; MSHW0551 is what the Intel version's firmware calls it.
    replace('drivers/platform/surface/surface_aggregator_registry.c',
            ('after', 'static const struct acpi_device_id ssam_platform_hub_acpi_match[] = {\n',
             '	/* dessert: Surface Laptop 7 (Intel) */\n	{ "MSHW0551", (unsigned long)ssam_node_group_sl7 },\n\n'))

    # The touch controller (IPTS, HECI function 8086:9d3e or 8086:34e4) reads memory that is not mapped for it and fails behind the IOMMU
    # ("DMAR: [DMA Read NO_PASID] ... PTE Read access is not set"). linux-surface solves it the same way; here only on Microsoft's computers.
    replace('drivers/iommu/intel/iommu.c',
            ('after', '''		if ((iommu_identity_mapping & IDENTMAP_AZALIA) && IS_AZALIA(pdev))
			return IOMMU_DOMAIN_IDENTITY;
''', '''
		/* dessert: Surface touch screens (kernel/small_changes.py) */
		if (pdev->vendor == PCI_VENDOR_ID_INTEL && (pdev->device == 0x9d3e || pdev->device == 0x34e4) &&
		    dmi_match(DMI_SYS_VENDOR, "Microsoft Corporation")) {
			pci_info(pdev, "dessert: touch controller, no address translation\\n");
			return IOMMU_DOMAIN_IDENTITY;
		}
'''))
    # Ported from linux-surface "iommu: Use IOMMU passthrough mode for IPTS" and "mei: me: Add Icelake device ID for iTouch" (Dorian Stoll).
    # Ice Lake's id of that function (Surface Laptop 3) is missing in the ME driver, the other generations are there.
    replace('drivers/misc/mei/hw-me-regs.h',
            ('after', '#define PCI_DEVICE_ID_INTEL_MEI_ICP_LP     0x34E0  /* Ice Lake Point LP */\n',
             '#define PCI_DEVICE_ID_INTEL_MEI_ICP_LP_3   0x34E4  /* dessert: Ice Lake Point LP, touch */\n'))
    replace('drivers/misc/mei/pci-me.c',
            ('after', '\t{PCI_DEVICE_DATA(INTEL, MEI_ICP_LP, MEI_ME_PCH12_CFG)},\n',
             '\t{PCI_DEVICE_DATA(INTEL, MEI_ICP_LP_3, MEI_ME_PCH12_CFG)},\n'))


# ---- system ----

def intel_vbtn():
    """2-in-1 laptops also report "tablet mode" and "docked" through this driver, and some repeat that after every sleep. The driver counted it as
    something that wakes the laptop. So a sleep that only an alarm had ended looked like a pressed button, and the ACPI power button
    (kernel/capiva/0001) lit the screen. Only a press counts now, not the release either. The idea is from CapivaOS (their issue 753)."""
    replace('drivers/platform/x86/intel/vbtn.c',
            ('''	if (priv->wakeup_mode) {
		pm_wakeup_hard_event(&device->dev);

		/*
		 * Skip reporting an evdev event for button wake events,
		 * mirroring how the drivers/acpi/button.c code skips this too.
		 */
		if (ke->type == KE_KEY)
			return;
	}
''', '''	/*
	 * dessert: asleep, a pressed button wakes the laptop and is not reported as a key, as in drivers/acpi/button.c.
	 * The switches are only passed on: they say how the laptop stands, not that somebody wants it awake.
	 */
	if (priv->wakeup_mode && ke->type == KE_KEY) {
		if (val)
			pm_wakeup_hard_event(&device->dev);
		return;
	}
'''))


def speakup():
    """The screen reader copies one line of the text screen into 256 characters. A row can be longer, and then the kernel stops (issue 41)."""
    replace('drivers/accessibility/speakup/main.c',
            ('''		buf[i++] = get_char(vc, (u_short *)from, &tmp);
		from += 2;
		if (i >= vc->vc_size_row)
			break;
''', '''		buf[i++] = get_char(vc, (u_short *)from, &tmp);
		from += 2;
		/* dessert: a space and a zero still have to fit behind the text (kernel/small_changes.py) */
		if (i >= min_t(int, vc->vc_size_row, ARRAY_SIZE(buf) - 2))
			break;
'''))


def selinux():
    """SELinux only logs ("permissive") when the kernel command line has dessert_permissive, even if Android's init asks for enforcing.

    SELINUX_ENFORCE=1 in dessert.cfg is the way back: usb/selinux_enforce.sh writes 1 to
    /sys/module/kernel/parameters/dessert_selinux_enforce before a policy is loaded, and then this boot enforces like any other Android.
    The parameter cannot be set on the command line, nor after the policy is loaded.
    """
    replace('security/selinux/selinuxfs.c',
            ('before', 'static ssize_t sel_write_enforce(struct file *file, const char __user *buf,\n', r'''/* dessert: kernel/small_changes.py, selinux() */
static bool dessert_permissive;

static int __init dessert_permissive_param(char *unused)
{
	dessert_permissive = true;
	return 1;
}
__setup("dessert_permissive", dessert_permissive_param);

static int dessert_enforce_set(const char *val, const struct kernel_param *kp)
{
	bool enforce;
	int err = kstrtobool(val, &enforce);

	if (err)
		return err;
	/* one way only, and only between the start of user space and the loading of the policy */
	if (!enforce || system_state != SYSTEM_RUNNING || selinux_initialized())
		return -EPERM;
	dessert_permissive = false;
	return 0;
}

static int dessert_enforce_get(char *buf, const struct kernel_param *kp)
{
	return sysfs_emit(buf, "%d\n", !dessert_permissive);
}

static const struct kernel_param_ops dessert_enforce_ops = {
	.set = dessert_enforce_set,
	.get = dessert_enforce_get,
};
/* __core_param_cb: core_param_cb() would put this file's name into the parameter's */
__core_param_cb(dessert_selinux_enforce, &dessert_enforce_ops, NULL, 0600);

'''),
            ('after', '\tnew_value = !!scan_value;\n', r'''	if (new_value && dessert_permissive) {
		pr_warn_once("SELinux: dessert_permissive: staying permissive\n");
		new_value = false;
	}
'''))


def ashmem():
    """Android's ashmem calls on memfd files. The kernel has them in Rust (ashmem.rs), and this kernel is built without Rust.
    Google's mm/Makefile already lists memfd-ashmem-shim.o, but the tree has no such file."""
    shutil.copyfile(HERE / 'memfd-ashmem-shim.c', TREE / 'mm/memfd-ashmem-shim.c')
    replace('mm/Kconfig', ('before', 'config MEMFD_CREATE\n', '''config MEMFD_ASHMEM_SHIM
	def_bool y
	depends on MEMFD_CREATE && !ASHMEM
	help
	  Dessert: the ashmem ioctls on memfd files in C, for a kernel without
	  Rust. libcutils only uses memfd when the kernel answers them.

'''))
    # mm/shmem.c calls ashmem_memfd_ioctl() in three places that ask for the Rust driver
    file = TREE / 'mm/shmem.c'
    text = file.read_text()
    old = '#ifdef CONFIG_ASHMEM\n'
    if text.count(old) != 3:
        sys.exit(f'small_changes: mm/shmem.c: {old.strip()} found {text.count(old)} times, expected 3')
    file.write_text(text.replace(old, '#if defined(CONFIG_ASHMEM) || defined(CONFIG_MEMFD_ASHMEM_SHIM)\n'))


def kernelsu():
    """KernelSU inside the kernel instead of as a module. Its sources stay in their git checkout next to the tree: the version number the
    manager app checks is the number of commits there."""
    source = TREE.parent / 'inputs/KernelSU/kernel'
    link = TREE / 'drivers/kernelsu'
    if not (source / 'Kbuild').exists():
        sys.exit(f'small_changes: no KernelSU in {source} (kernel/fetch_kernel_sources.sh)')
    link.unlink(missing_ok=True)
    link.symlink_to('../../inputs/KernelSU/kernel')
    makefile = TREE / 'drivers/Makefile'
    makefile.write_text(makefile.read_text() + '\n# dessert: kernel/small_changes.py\nobj-$(CONFIG_KSU)\t\t+= kernelsu/\n')
    kconfig = TREE / 'drivers/Kconfig'
    text = kconfig.read_text().rstrip()
    if not text.endswith('endmenu'):
        sys.exit('small_changes: drivers/Kconfig does not end with endmenu')
    kconfig.write_text(text[:-len('endmenu')] + 'source "drivers/kernelsu/Kconfig"\n\nendmenu\n')

    # Built as a module, KernelSU gets its options as -D on the command line, and some of its files count on that. It asks with #ifdef, so an
    # option that is off must not be defined at all.
    kbuild = source / 'Kbuild'
    begin, end = '# dessert: options (begin)\n', '# dessert: options (end)\n'
    lines = ''.join(f'ccflags-$({name}) += -D{name}=1\n' for name in (
        'CONFIG_KSU_DEBUG', 'CONFIG_KSU_DISABLE_MANAGER', 'CONFIG_KSU_DISABLE_POLICY', 'CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER'))
    text = kbuild.read_text()
    for b, e in ((begin, end), ('# dessert: in-tree build (begin)\n', '# dessert: in-tree build (end)\n')):     # an earlier run's lines
        if b in text:
            text = text[:text.index(b)] + text[text.index(e) + len(e):]
    kbuild.write_text(text.rstrip('\n') + '\n\n' + begin + lines + end)


def main():
    global TREE
    TREE = pathlib.Path(sys.argv[1]).resolve()
    for change in (i915, color_depth, ultrawide, amdgpu, realtek, samsung_max98390, soundwire, surface, intel_vbtn, speakup, selinux, ashmem, kernelsu):
        change()
        print('small_changes:', change.__name__)


if __name__ == '__main__':
    main()
