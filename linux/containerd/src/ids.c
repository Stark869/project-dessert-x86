#include "ids.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *packages_list_path;
static const char *client_packages[CLIENT_PACKAGES_MAX];
static int client_package_count;
static const char *compositor_package;

void set_packages_list(const char *path) { packages_list_path = path; }

int add_client_package(const char *package)
{
	if (client_package_count >= CLIENT_PACKAGES_MAX)
		return -1;
	client_packages[client_package_count++] = package;
	return 0;
}

void set_compositor_package(const char *package) { compositor_package = package; }

/* packages.list: "<package> <app id> <debuggable> <data dir> <seinfo> <gids>" per line. */
unsigned find_package_app_id(const char *package)
{
	char line[1024];
	size_t n = package ? strlen(package) : 0;
	unsigned id = 0;
	if (!n)
		return 0;
	FILE *f = fopen(packages_list_path ? packages_list_path : PACKAGES_LIST, "re");
	if (!f)
		return 0;
	while (!id && fgets(line, sizeof line, f))
		if (!strncmp(line, package, n) && line[n] == ' ')
			id = (unsigned)strtoul(line + n + 1, NULL, 10);
	fclose(f);
	return id >= 10000 && id < AID_USER_OFFSET ? id : 0; /* an app id, never root or a system uid */
}

unsigned find_compositor_app_id(void)
{
	unsigned id = compositor_package ? find_package_app_id(compositor_package) : 0;
	return id ? id : AID_SYSTEM;
}

int is_compositor_uid(unsigned uid)
{
	return uid % AID_USER_OFFSET == AID_SYSTEM || uid % AID_USER_OFFSET == find_compositor_app_id();
}

int is_trusted_uid(unsigned uid)
{
	if (uid == 0 || uid % AID_USER_OFFSET == AID_SYSTEM)
		return 1;
	for (int i = 0; i < client_package_count; i++) {
		unsigned id = find_package_app_id(client_packages[i]);
		if (id && uid % AID_USER_OFFSET == id)
			return 1;
	}
	return 0;
}

unsigned find_android_user(unsigned uid)
{
	return uid / AID_USER_OFFSET;
}

unsigned find_host_id_base(unsigned user_id)
{
	return HOST_ID_START + user_id * AID_USER_OFFSET;
}

static int is_lower_or_digit(char c) { return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'); }

/* first is the class of the first character, rest the extra characters allowed after it. */
static int is_word(const char *s, int (*first)(char), const char *rest, size_t max)
{
	size_t len = s ? strlen(s) : 0;
	if (!len || len > max || !first(s[0]))
		return 0;
	for (size_t i = 1; i < len; i++)
		if (!is_lower_or_digit(s[i]) && !strchr(rest, s[i]))
			return 0;
	return 1;
}

static int is_user_start(char c) { return (c >= 'a' && c <= 'z') || c == '_'; }

int is_valid_name(const char *name)
{
	return is_word(name, is_lower_or_digit, "-", 31);
}

int is_valid_user_name(const char *name)
{
	return is_word(name, is_user_start, "_-", 32) && strcmp(name, "root");
}
