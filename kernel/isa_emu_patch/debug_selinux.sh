#!/bin/sh
# Debug-only: boot param dessert_permissive keeps SELinux permissive (ignores setenforce 1). Idempotent.
set -e
F=/build/src/security/selinux/selinuxfs.c
if ! grep -q dessert_permissive $F; then
sed -i '/^static ssize_t sel_write_enforce(struct file \*file, const char __user \*buf,$/i \
static bool dessert_permissive;\
static int __init dessert_permissive_setup(char *s) { dessert_permissive = true; return 1; }\
__setup("dessert_permissive", dessert_permissive_setup);\
' $F
sed -i 's/^\tnew_value = !!scan_value;$/\tnew_value = !!scan_value;\n\tif (dessert_permissive \&\& new_value) {\n\t\tpr_warn_once("SELinux: dessert_permissive: ignoring setenforce 1\\n");\n\t\tnew_value = 0;\n\t}/' $F
fi
# The way out, for SELINUX_ENFORCE=1 (usb/selinux_enforce.sh): stage0 writes 1 to /sys/module/kernel/parameters/dessert_selinux_enforce before
# Android's init loads the policy, and setenforce 1 works for that boot. Without that write nothing above changes. Not settable on the kernel
# command line, and not once a policy is loaded. (__core_param_cb, not core_param_cb: that one puts the file's name before the parameter's.)
grep -q dessert_selinux_enforce $F || sed -i '/^__setup("dessert_permissive", dessert_permissive_setup);$/a \
static int dessert_selinux_enforce_set(const char *val, const struct kernel_param *kp)\
{\
	bool on;\
	int err = kstrtobool(val, \&on);\
\
	if (err || !on || system_state != SYSTEM_RUNNING || selinux_initialized())\
		return err ? err : -EPERM;\
	dessert_permissive = false;\
	return 0;\
}\
static int dessert_selinux_enforce_get(char *buf, const struct kernel_param *kp) { return sysfs_emit(buf, "%d\\n", !dessert_permissive); }\
static const struct kernel_param_ops dessert_selinux_enforce_ops = { .set = dessert_selinux_enforce_set, .get = dessert_selinux_enforce_get };\
__core_param_cb(dessert_selinux_enforce, \&dessert_selinux_enforce_ops, NULL, 0600);' $F
grep -q '^__core_param_cb(dessert_selinux_enforce' $F && grep -q 'if (dessert_permissive && new_value)' $F || { echo "debug_selinux.sh: the patch did not apply" >&2; exit 1; }
grep -n -A4 'new_value = !!scan_value' $F; grep -n dessert_permissive_setup $F
