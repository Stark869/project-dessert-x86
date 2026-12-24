/* libdessert_noccs.so: loaded into every program of Google's Apps Lab Linux (through the guest's /etc/ld.so.preload, written by
 * usb/appslab_gfx.sh). Makes Mesa's iris/anv drivers draw without CCS (render compression) by forcing INTEL_DEBUG=noccs: the Apps Lab
 * hand-off to Android draws CCS buffers as garbage on Intel (Galaxy Book4 Pro, Meteor Lake, Mesa 26.1.6, 2026-12-21). Mesa has no
 * config-file option for this; it reads INTEL_DEBUG from the environment, once, at driver start.
 *
 * Two ways in, because a bare setenv() in a constructor is not enough. Chromium apps (e.g. Naver Whale installed from its .deb)
 * rebuild their own environ after our constructor has run, wiping the value before the GPU process starts Mesa, so the app still drew
 * garbage even with the library preloaded (report dessert86-28528af3, boot-22: whale's GPU process carried the library but env was
 * empty). So we also interpose getenv(): because we are in ld.so.preload this getenv wins process-wide, and when a program asks for
 * INTEL_DEBUG and nothing in the live environ sets it, we hand back "noccs". A value the program really set (INTEL_DEBUG=perf, or
 * even empty) is kept; every other variable is answered from environ exactly as libc would. (This reaches only programs that run in
 * the guest rootfs, where the preload is loaded; Flatpak apps run in their own sandbox and need a flatpak override instead.)
 * Build: tools/appslab_noccs/build.sh. */
#include <stdlib.h>
#include <string.h>

extern char **environ;

/* Interpose libc getenv. For INTEL_DEBUG with nothing set in the environment, return "noccs"; otherwise behave as libc getenv. */
char *getenv(const char *name)
{
	size_t n = strlen(name);
	for (char **e = environ; e && *e; e++)
		if (strncmp(*e, name, n) == 0 && (*e)[n] == '=')
			return *e + n + 1;
	if (strcmp(name, "INTEL_DEBUG") == 0)
		return (char *)"noccs";
	return NULL;
}

/* Also set it in the environment, so child processes that do not carry the preload inherit it through exec. */
__attribute__((constructor)) static void dessert_noccs(void)
{
	setenv("INTEL_DEBUG", "noccs", 0);
}
