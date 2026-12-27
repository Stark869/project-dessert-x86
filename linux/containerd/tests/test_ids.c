/* Who may connect, which Android user a request acts for, names and the container's host ids. */
#include "check.h"
#include "ids.h"

#include <stdlib.h>
#include <unistd.h>

static void trusts_root_and_the_system_app_of_any_user(void)
{
	CHECK(is_trusted_uid(0));
	CHECK(is_trusted_uid(1000));
	CHECK(is_trusted_uid(1001000)); /* the system app of user 10 */
	CHECK(!is_trusted_uid(2000));    /* shell */
	CHECK(!is_trusted_uid(1010123)); /* an app of user 10 */
	CHECK(!is_trusted_uid(10123));   /* an app of user 0 */
}

static void the_android_user_comes_from_the_uid(void)
{
	CHECK(find_android_user(0) == 0);
	CHECK(find_android_user(1001000) == 10);
	CHECK(find_android_user(1101000) == 11);
}

/* Container ids sit below 2^31: Android routes only uids 0..2147483647 (netd's ip rules), so a higher
 * uid has no network. 100000 per user so a container uid keeps its value as the app id netd's eBPF looks
 * at; Android users would reach the range only from user 20000 on. */
static void container_ids_have_network_and_never_meet_android_users(void)
{
	CHECK(find_host_id_base(0) == 2000000000u);
	CHECK(find_host_id_base(10) == 2001000000u);
	CHECK(find_host_id_base(10) % 100000 == 0);
	CHECK(find_host_id_base(MAX_CONTAINER_USER) + CONTAINER_ID_COUNT - 1 <= 2147483647u);
	CHECK(find_host_id_base(0) > 19999u * 100000u + 99999u);
	CHECK(CONTAINER_ID_COUNT == 65536);
}

static void container_names(void)
{
	CHECK(is_valid_name("debian"));
	CHECK(is_valid_name("ubuntu-24"));
	CHECK(is_valid_name("0"));
	CHECK(is_valid_name("abcdefghijklmnopqrstuvwxyz01234")); /* 31 */
	CHECK(!is_valid_name("abcdefghijklmnopqrstuvwxyz012345"));
	CHECK(!is_valid_name(""));
	CHECK(!is_valid_name("-x"));
	CHECK(!is_valid_name("Debian"));
	CHECK(!is_valid_name("a/b"));
	CHECK(!is_valid_name(".."));
	CHECK(!is_valid_name("a.b"));
	CHECK(!is_valid_name(NULL));
}

static void user_names(void)
{
	CHECK(is_valid_user_name("user"));
	CHECK(is_valid_user_name("_apt"));
	CHECK(is_valid_user_name("mateus-s_2"));
	CHECK(!is_valid_user_name("root"));
	CHECK(!is_valid_user_name("2x"));
	CHECK(!is_valid_user_name("Mateus"));
	CHECK(!is_valid_user_name("a:b"));
	CHECK(!is_valid_user_name(""));
	CHECK(!is_valid_user_name("abcdefghijklmnopqrstuvwxyz0123456"));
	CHECK(!is_valid_user_name(NULL));
}

/* Project Dessert x86: Google's platform key is not ours, so the terminal and the compositor are ordinary apps with
 * their own uids. The daemon trusts the packages it was started with (--client-package), by the app id
 * PackageManager gave them (/data/system/packages.list), in every Android user. */
static const char *write_packages_list(void)
{
	static char path[64];
	snprintf(path, sizeof path, "/tmp/dessert-ids-packages-XXXXXX"); /* mkstemp fills the X's in: fresh each call */
	int fd = mkstemp(path);
	const char *text =
		"com.android.providers.media.module 10077 0 /data/user/0/com.android.providers.media.module media:privapp 3003\n"
		"org.dessert86.linux 10234 0 /data/user/0/org.dessert86.linux default:targetSdkVersion=35 3003\n"
		"org.dessert86.wayland 10240 0 /data/user/0/org.dessert86.wayland default:targetSdkVersion=35 none\n"
		"org.dessert86.linuxx 10999 0 /data/user/0/org.dessert86.linuxx default none\n";
	if (fd >= 0) {
		if (write(fd, text, strlen(text)) < 0) { /* the checks below fail */ }
		close(fd);
	}
	return path;
}

static void trusts_the_client_packages_of_any_user(void)
{
	const char *list = write_packages_list();
	set_packages_list(list);
	CHECK(!is_trusted_uid(10234));          /* not named yet */
	add_client_package("org.dessert86.linux");
	CHECK(find_package_app_id("org.dessert86.linux") == 10234);
	CHECK(find_package_app_id("org.dessert86") == 0);       /* a prefix is not a package */
	CHECK(find_package_app_id("org.dessert86.missing") == 0);
	CHECK(is_trusted_uid(10234));           /* user 0 */
	CHECK(is_trusted_uid(1010234));         /* user 10 */
	CHECK(!is_trusted_uid(1010999));        /* org.dessert86.linuxx: a longer name is another package */
	CHECK(!is_trusted_uid(1010077));        /* another app */
	CHECK(is_trusted_uid(0) && is_trusted_uid(1001000)); /* root and the system uid still */
	unlink(list);
	set_packages_list(NULL);
}

static void the_compositor_owns_the_wayland_folders(void)
{
	const char *list = write_packages_list();
	set_packages_list(list);
	CHECK(find_compositor_app_id() == AID_SYSTEM);   /* CapivaOS: the system uid */
	set_compositor_package("org.dessert86.wayland");
	CHECK(find_compositor_app_id() == 10240);
	CHECK(is_compositor_uid(1010240));
	CHECK(is_compositor_uid(1001000));               /* the system uid stays one */
	CHECK(!is_compositor_uid(1010234));
	set_compositor_package("org.dessert86.missing");
	CHECK(find_compositor_app_id() == AID_SYSTEM);   /* not installed: fall back */
	unlink(list);
	set_packages_list(NULL);
}

int main(void)
{
	RUN(trusts_root_and_the_system_app_of_any_user);
	RUN(the_android_user_comes_from_the_uid);
	RUN(container_ids_have_network_and_never_meet_android_users);
	RUN(container_names);
	RUN(user_names);
	RUN(trusts_the_client_packages_of_any_user);
	RUN(the_compositor_owns_the_wayland_folders);
	return CHECK_DONE();
}
