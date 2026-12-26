/*
 * test_props -- the system properties Android's programs need before they talk to each other, in a guest where Android's init does not run
 * (thermal/qemu_test.py, modem/qemu_test.sh).
 *
 * init makes /dev/__properties__: a file "property_info" that says which SELinux label each property has, and the memory for the values.
 * Here every property has the same label, so property_info is the smallest file libpropertyinfoparser accepts (AOSP: system/core/
 * property_service/libpropertyinfoparser/include/property_info_parser/property_info_parser.h). All numbers in it are offsets from its start.
 */
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

/* in bionic, not in the NDK's headers */
extern int __system_property_area_init(void) __attribute__((weak));
extern int __system_property_add(const char *name, unsigned int name_size, const char *value, unsigned int value_size) __attribute__((weak));

static const struct {
	uint32_t version, oldest_version, size, labels, types, root;
	uint32_t label_count, label[1];
	uint32_t type_count;
	struct {
		uint32_t entry, child_count, children, prefix_count, prefixes, exact_count, exacts;
	} node;
	struct {
		uint32_t name, name_length, label, type;
	} entry;
	char label_text[28], empty[4];
} info = {
#define AT(field) offsetof(typeof(info), field)
	.version = 1, .oldest_version = 1, .size = sizeof(info),
	.labels = AT(label_count), .types = AT(type_count), .root = AT(node),
	.label_count = 1, .label = { AT(label_text) },
	.node.entry = AT(entry),				/* no children: this is for every property */
	.entry = { .name = AT(empty), .label = 0, .type = ~0u },
	.label_text = "u:object_r:default_prop:s0",
};

int main(void)
{
	static const char *const properties[][2] = { { "servicemanager.ready", "true" }, { "ro.property_service.version", "2" } };
	FILE *file;

	if (!__system_property_area_init || !__system_property_add)
		return puts("test_props: not Android's libc"), 1;
	mkdir("/dev/__properties__", 0711);
	file = fopen("/dev/__properties__/property_info", "w");
	if (!file || fwrite(&info, sizeof(info), 1, file) != 1 || fclose(file))
		return perror("test_props: property_info"), 1;
	chmod("/dev/__properties__/property_info", 0444);
	if (__system_property_area_init())
		return puts("test_props: no property area"), 1;
	for (size_t i = 0; i < sizeof(properties) / sizeof(*properties); i++)
		if (__system_property_add(properties[i][0], strlen(properties[i][0]), properties[i][1], strlen(properties[i][1])))
			return printf("test_props: %s not set\n", properties[i][0]), 1;
	return 0;
}
