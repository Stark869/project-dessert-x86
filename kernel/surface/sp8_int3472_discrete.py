import sys
p = sys.argv[1]; s = open(p).read()
tag = 'dessert: Surface Pro 8/9 GPIO 0x08/0x10'
if tag not in s:
    def rep(a, b):
        global s
        assert s.count(a) == 1, a
        s = s.replace(a, b)
    rep('#include <linux/dmi.h>\n', '#include <linux/dmi.h>\n\n/* ' + tag + ' (gbOS86 PR #158, hardware-tested on an SP8): two extra power-rail\n'
        ' * GPIO types that other laptops do not have; anywhere else they stay unknown and ignored, as before. */\n'
        'static bool int3472_surface_pro_8_9(void)\n{\n'
        '\treturn dmi_match(DMI_SYS_VENDOR, "Microsoft Corporation") &&\n'
        '\t       (dmi_match(DMI_PRODUCT_NAME, "Surface Pro 8") || dmi_match(DMI_PRODUCT_NAME, "Surface Pro 9"));\n}\n')
    a = '\ttype = FIELD_GET(INT3472_GPIO_DSM_TYPE, obj->integer.value);\n'
    rep(a, a + '\tif ((type == 0x08 || type == 0x10) && !int3472_surface_pro_8_9())\n\t\ttype = 0xff;\n')
    rep('\tcase INT3472_GPIO_TYPE_HANDSHAKE:\n\t\t*con_id = "dvdd";\n',
        '\tcase 0x08:\t/* Surface Pro 8/9: extra power rail */\n\t\t*con_id = "pwr1";\n\t\t*gpio_flags = GPIO_ACTIVE_HIGH;\n\t\tbreak;\n'
        '\tcase 0x10:\t/* Surface Pro 8/9: second rail, only held */\n\t\t*con_id = "pwr2";\n\t\t*gpio_flags = GPIO_ACTIVE_HIGH;\n\t\tbreak;\n'
        '\tcase INT3472_GPIO_TYPE_HANDSHAKE:\n\t\t*con_id = "dvdd";\n')
    rep('\tcase INT3472_GPIO_TYPE_POWER_ENABLE:\n\tcase INT3472_GPIO_TYPE_HANDSHAKE:\n\t\tgpio = skl_int3472_gpiod_get_from_temp_lookup(',
        '\tcase INT3472_GPIO_TYPE_POWER_ENABLE:\n\tcase INT3472_GPIO_TYPE_HANDSHAKE:\n\tcase 0x08:\n\tcase 0x10:\n\t\tgpio = skl_int3472_gpiod_get_from_temp_lookup(')
    rep('\t\tdefault: /* Never reached */\n\t\t\tret = -EINVAL;\n',
        '\t\tcase 0x08:\n\t\t\tret = skl_int3472_register_regulator(int3472, gpio, enable_time_us, con_id, NULL);\n'
        '\t\t\tif (ret)\n\t\t\t\tdev_err_probe(int3472->dev, ret, "Failed to register regulator\\n");\n\t\t\tbreak;\n'
        '\t\tcase 0x10:\n\t\t\tret = 0;\t/* the pin stays requested (driven inactive), as in PR #158 */\n\t\t\tbreak;\n'
        '\t\tdefault: /* Never reached */\n\t\t\tret = -EINVAL;\n')
    open(p, 'w').write(s)
print('surface: INT3472 GPIO 0x08/0x10 power rails (Surface Pro 8/9 only)')
