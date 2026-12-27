// SPDX-License-Identifier: GPL-2.0
/*
 * Dessert: a memfd that can be asked what an ashmem file can be asked.
 *
 * Apps share memory through libcutils. It takes a memfd for that, but first tries whether the kernel answers ashmem's questions about one;
 * older apps go on asking them. Google's kernel answers in Rust (ashmem.rs), which ours is built without. mm/shmem.c calls the function at
 * the end for every ioctl on a memfd. Tested by kernel/isa_emu_test/run_ashmem_qemu.py.
 */
#include <linux/fs.h>
#include <linux/memfd.h>
#include <linux/mman.h>
#include <linux/uaccess.h>
#include "../drivers/staging/android/ashmem.h"

/*
 * What does not depend on the file. ashmem lets the kernel take back memory that is not "pinned"; a memfd keeps all of it, so it is always
 * pinned and never purged. Name and size are given when the memfd is made and cannot be set here.
 */
static const struct {
	unsigned int cmd;
	int answer;
} same_for_all[] = {
	{ ASHMEM_PIN,			ASHMEM_NOT_PURGED },
	{ ASHMEM_UNPIN,			0 },
	{ ASHMEM_GET_PIN_STATUS,	ASHMEM_IS_PINNED },
	{ ASHMEM_SET_NAME,		-EINVAL },
	{ ASHMEM_SET_SIZE,		-EINVAL },
};

/* 32-bit programs have other numbers for the calls whose argument is shorter there. */
static unsigned int number_for_64_bit(unsigned int cmd)
{
#ifdef CONFIG_COMPAT
	if (cmd == COMPAT_ASHMEM_SET_SIZE)
		return ASHMEM_SET_SIZE;
	if (cmd == COMPAT_ASHMEM_SET_PROT_MASK)
		return ASHMEM_SET_PROT_MASK;
	if (cmd == COMPAT_ASHMEM_GET_FILE_ID)
		return ASHMEM_GET_FILE_ID;
#endif
	return cmd;
}

/* 1: can be written, 0: sealed against it, or an error */
static long writable(struct file *memfd)
{
	long seals = memfd_fcntl(memfd, F_GET_SEALS, 0);

	return seals < 0 ? seals : !(seals & (F_SEAL_WRITE | F_SEAL_FUTURE_WRITE));
}

/* Only writing can be forbidden, and not allowed again: a seal stays. Memory that is mapped already can still be written, as with ashmem. */
static long limit_access(struct file *memfd, bool keep_writable)
{
	long now = writable(memfd);

	if (now < 0 || now == keep_writable)
		return min(now, 0L);
	if (keep_writable)
		return -EINVAL;
	return min(memfd_fcntl(memfd, F_ADD_SEALS, F_SEAL_FUTURE_WRITE), 0L);
}

/* The name given to memfd_create(), without what the kernel put in front of it. ashmem's names are at most 255 characters long. */
static long tell_name(struct file *memfd, char __user *to)
{
	struct name_snapshot whole;
	const char *name;
	size_t len;
	long err;

	take_dentry_name_snapshot(&whole, memfd->f_path.dentry);
	name = whole.name.name;
	name += str_has_prefix(name, "memfd:");
	len = strnlen(name, ASHMEM_NAME_LEN - 1);
	err = copy_to_user(to, name, len) || put_user('\0', to + len) ? -EFAULT : 0;
	release_dentry_name_snapshot(&whole);
	return err;
}

/* as wide as the caller's number says */
static long tell_id(struct file *memfd, unsigned int width, void __user *to)
{
	unsigned long id = file_inode(memfd)->i_ino;

	return width == sizeof(u32) ? put_user((u32)id, (u32 __user *)to) : put_user(id, (unsigned long __user *)to);
}

long ashmem_memfd_ioctl(struct file *memfd, unsigned int asked, unsigned long arg)
{
	unsigned int cmd = number_for_64_bit(asked);
	long can_write;

	for (int i = 0; i < ARRAY_SIZE(same_for_all); i++)
		if (same_for_all[i].cmd == cmd)
			return same_for_all[i].answer;

	if (cmd == ASHMEM_GET_SIZE)
		return i_size_read(file_inode(memfd));
	if (cmd == ASHMEM_GET_NAME)
		return tell_name(memfd, (char __user *)arg);
	if (cmd == ASHMEM_GET_FILE_ID)
		return tell_id(memfd, _IOC_SIZE(asked), (void __user *)arg);
	if (cmd == ASHMEM_SET_PROT_MASK)
		return limit_access(memfd, arg & PROT_WRITE);
	if (cmd == ASHMEM_GET_PROT_MASK) {
		can_write = writable(memfd);
		return can_write < 0 ? can_write : PROT_READ | PROT_EXEC | (can_write ? PROT_WRITE : 0);
	}
	if (cmd == ASHMEM_PURGE_ALL_CACHES)		/* there are none, but not everyone may ask */
		return capable(CAP_SYS_ADMIN) ? 0 : -EPERM;
	return -ENOTTY;					/* libcutils: "no ashmem here" */
}
