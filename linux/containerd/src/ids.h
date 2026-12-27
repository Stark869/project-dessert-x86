/*
 * Peers, Android users, names and the host ids of a container (PROTOCOL.md, "Names" and "Container
 * layout"; README, "User ids").
 */
#pragma once

#define AID_SYSTEM 1000
#define AID_USER_OFFSET 100000u
/* UserHandle.MAX_SECONDARY_USER_ID: Integer.MAX_VALUE / PER_USER_RANGE. */
#define MAX_ANDROID_USER 21474u
/* The first container host id, a multiple of AID_USER_OFFSET below 2^31: netd routes only uids
 * 0..2147483647 (its ip rules' uidrange), so higher uids have no network. Android users reach it only from
 * user 20000 on. */
#define HOST_ID_START 2000000000u
/* The last Android user whose container range still ends below 2^31. */
#define MAX_CONTAINER_USER ((2147483647u - HOST_ID_START - CONTAINER_ID_COUNT + 1u) / AID_USER_OFFSET)
#define CONTAINER_ID_COUNT 65536u
/* The person's account inside every container. */
#define CONTAINER_USER_ID 1000u
/* media_rw: the group of Android's storage (vold's external volumes, MediaProvider's files). */
#define AID_MEDIA_RW 1023u
/* make_idmap_userns_keeping: no uid kept as itself. */
#define NO_KEPT_UID 0xffffffffu
/* Where host gid media_rw shows inside a container: the first id past its range, so it is only ever a
 * supplementary group of the person's account (README, "External storage"). */
#define CONTAINER_MEDIA_RW_GID CONTAINER_ID_COUNT

/* Root, the system app (android.uid.system) of any user (HSUM runs it as user 10, uid 1001000), or (Project Dessert x86)
 * a client package's app in any user. */
int is_trusted_uid(unsigned uid);

/* Project Dessert x86: Google's platform key is not ours, so the terminal and the compositor are ordinary apps. main.c names
 * them (--client-package, --compositor-package); their app ids come from PackageManager's packages.list, read
 * at each use (an app reinstalled under another uid keeps working). */
#define PACKAGES_LIST "/data/system/packages.list"
#define CLIENT_PACKAGES_MAX 4
/* NULL: PACKAGES_LIST (tests point it at a file of their own). */
void set_packages_list(const char *path);
/* Returns -1 when CLIENT_PACKAGES_MAX are already named. */
int add_client_package(const char *package);
void set_compositor_package(const char *package);
/* The package's app id (uid in user 0), 0 when it is not installed. */
unsigned find_package_app_id(const char *package);
/* Who owns /data/misc/<wayland>/<user> and the sound pipes: the compositor package, else the system uid. */
unsigned find_compositor_app_id(void);
int is_compositor_uid(unsigned uid);
unsigned find_android_user(unsigned uid);
/* Host uid and gid of a container's id 0 for this Android user. */
unsigned find_host_id_base(unsigned user_id);
/* [a-z0-9][a-z0-9-]{0,30} */
int is_valid_name(const char *name);
/* [a-z_][a-z0-9_-]{0,31}, never "root" */
int is_valid_user_name(const char *name);
