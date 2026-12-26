// SPDX-License-Identifier: GPL-2.0
/*
 * Dessert: the ashmem ioctls on memfd files in C.
 *
 * Android's libcutils makes shared memory with memfd if the kernel answers ASHMEM_GET_SIZE on such a file, and looks for /dev/ashmem
 * otherwise. The kernel's answer is ashmem_memfd_ioctl() in drivers/staging/android/ashmem.rs. Without Rust there is neither, and no
 * program can share a bitmap. This file does what that function does; the numbers are in ashmem.h and uapi/ashmem.h.
 */
#include <linux/capability.h>
#include <linux/dcache.h>
#include <linux/fs.h>
#include <linux/memfd.h>
#include <linux/mman.h>
#include <linux/string.h>
#include <linux/uaccess.h>
#include "../drivers/staging/android/ashmem.h"

/* ashmem's protection mask in terms of memfd: "not writable" is one of these seals. Reading and executing cannot be taken away. */
#define READ_ONLY_SEALS (F_SEAL_WRITE | F_SEAL_FUTURE_WRITE)

static long get_prot(struct file *file)
{
	long seals = memfd_fcntl(file, F_GET_SEALS, 0);

	if (seals < 0)
		return seals;
	return seals & READ_ONLY_SEALS ? PROT_READ | PROT_EXEC : PROT_READ | PROT_EXEC | PROT_WRITE;
}

static long set_prot(struct file *file, unsigned long wanted)
{
	long now = get_prot(file), err;

	if (now < 0)
		return now;
	if (!(now & PROT_WRITE))
		return wanted & PROT_WRITE ? -EINVAL : 0;	/* a seal is for ever */
	if (wanted & PROT_WRITE)
		return 0;
	err = memfd_fcntl(file, F_ADD_SEALS, F_SEAL_FUTURE_WRITE);
	return err < 0 ? err : 0;
}

/* The name the file was made with; the kernel puts "memfd:" in front of it. */
static long get_name(struct file *file, void __user *to)
{
	char name[ASHMEM_NAME_LEN] = {};
	struct name_snapshot full;

	take_dentry_name_snapshot(&full, file->f_path.dentry);
	strscpy(name, full.name.name + (strstarts(full.name.name, "memfd:") ? strlen("memfd:") : 0));
	release_dentry_name_snapshot(&full);
	return copy_to_user(to, name, strlen(name) + 1) ? -EFAULT : 0;
}

long ashmem_memfd_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
{
	struct inode *inode = file_inode(file);

	switch (cmd) {
	case ASHMEM_GET_SIZE:
		return i_size_read(inode);
	case ASHMEM_GET_NAME:
		return get_name(file, (void __user *)arg);
	case ASHMEM_GET_PROT_MASK:
		return get_prot(file);
	case ASHMEM_SET_PROT_MASK:
#ifdef CONFIG_COMPAT
	case COMPAT_ASHMEM_SET_PROT_MASK:
#endif
		return set_prot(file, arg);
	case ASHMEM_GET_FILE_ID:
		return put_user((unsigned long)inode->i_ino, (unsigned long __user *)arg);
#ifdef CONFIG_COMPAT
	case COMPAT_ASHMEM_GET_FILE_ID:
		return put_user((u32)inode->i_ino, (u32 __user *)compat_ptr(arg));
	case COMPAT_ASHMEM_SET_SIZE:
#endif
	/* libcutils gives name and size to memfd_create() and ftruncate(), so nobody has a reason to call these */
	case ASHMEM_SET_SIZE:
	case ASHMEM_SET_NAME:
		return -EINVAL;
	/* memory of a memfd is never taken away: always "pinned", nothing is ever "purged" */
	case ASHMEM_PIN:
		return ASHMEM_NOT_PURGED;
	case ASHMEM_UNPIN:
		return 0;
	case ASHMEM_GET_PIN_STATUS:
		return ASHMEM_IS_PINNED;
	case ASHMEM_PURGE_ALL_CACHES:
		return capable(CAP_SYS_ADMIN) ? 0 : -EPERM;
	}
	return -ENOTTY;
}
