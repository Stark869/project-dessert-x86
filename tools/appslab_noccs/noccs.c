/* libdessert_noccs.so: loaded into every program of Google's Apps Lab Linux (through the guest's /etc/ld.so.preload, written by
 * usb/appslab_gfx.sh). Sets INTEL_DEBUG=noccs before Mesa starts, unless the program already has INTEL_DEBUG: Mesa's iris/anv
 * drivers then draw without CCS (render compression), which the Apps Lab hand-off to Android draws as garbage on Intel (Galaxy Book4
 * Pro, Meteor Lake, Mesa 26.1.6, 2026-12-21). Mesa has no config-file option for this; it reads INTEL_DEBUG once, at driver start.
 * Build: tools/appslab_noccs/build.sh. */
#include <stdlib.h>

__attribute__((constructor)) static void dessert_noccs(void)
{
	setenv("INTEL_DEBUG", "noccs", 0);
}
