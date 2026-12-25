// SPDX-License-Identifier: GPL-2.0-only
/*
 * For tests only. Asks for pages of the calling process the way parts of the
 * kernel do that no system call reaches without a guest or a device:
 *
 * ASK_WORK   as KVM's worker does when a processor goes on without its page
 *            (virt/kvm/async_pf.c, async_pf_execute): on the kernel's own
 *            workqueue, always to write, and ready to have its lock dropped
 * ASK_HOLD   as a caller that keeps the memory lock and can't have it dropped
 *
 * and says what each was answered, and after how long.
 */
#include <linux/ktime.h>
#include <linux/miscdevice.h>
#include <linux/mm.h>
#include <linux/module.h>
#include <linux/sched/mm.h>
#include <linux/slab.h>
#include <linux/uaccess.h>
#include <linux/workqueue.h>

#define ASK_WORK 0
#define ASK_HOLD 1
#define ASK_MOST 1024

struct ask {
	u64 addresses; /* u64 each */
	u64 answers; /* struct answered each */
	u32 count;
	u32 how;
};

struct answered {
	s64 answer;
	u64 took_ns;
};

#define ASK _IOWR('e', 1, struct ask)

struct asked {
	struct work_struct work;
	struct mm_struct *mm;
	u64 address;
	u64 began;
	struct answered answered;
};

static void asker_work(struct work_struct *work)
{
	struct asked *asked = container_of(work, struct asked, work);
	int locked = 1;

	mmap_read_lock(asked->mm);
	asked->answered.answer =
		get_user_pages_remote(asked->mm, asked->address, 1, FOLL_WRITE, NULL, &locked);
	if (locked)
		mmap_read_unlock(asked->mm);
	asked->answered.took_ns = ktime_get_ns() - asked->began;
}

static void asker_hold(struct asked *asked)
{
	mmap_read_lock(asked->mm);
	asked->answered.answer = get_user_pages(asked->address, 1, 0, NULL);
	mmap_read_unlock(asked->mm);
	asked->answered.took_ns = ktime_get_ns() - asked->began;
}

static long asker_ioctl(struct file *file, unsigned int command, unsigned long argument)
{
	struct asked *all;
	struct ask ask;
	long error = 0;
	u32 at;

	if (command != ASK)
		return -ENOTTY;
	if (copy_from_user(&ask, (void __user *)argument, sizeof(ask)))
		return -EFAULT;
	if (!ask.count || ask.count > ASK_MOST || ask.how > ASK_HOLD)
		return -EINVAL;
	all = kvcalloc(ask.count, sizeof(*all), GFP_KERNEL);
	if (!all)
		return -ENOMEM;
	for (at = 0; at < ask.count; at++) {
		if (get_user(all[at].address, (u64 __user *)(uintptr_t)ask.addresses + at)) {
			error = -EFAULT;
			goto out;
		}
		all[at].mm = current->mm;
		INIT_WORK(&all[at].work, asker_work);
	}
	for (at = 0; at < ask.count; at++) {
		all[at].began = ktime_get_ns();
		if (ask.how == ASK_WORK)
			schedule_work(&all[at].work);
		else
			asker_hold(&all[at]);
	}
	/* As the end of a machine does: whatever happens, they are waited for. */
	for (at = 0; at < ask.count && ask.how == ASK_WORK; at++)
		flush_work(&all[at].work);
	for (at = 0; at < ask.count; at++)
		if (copy_to_user((struct answered __user *)(uintptr_t)ask.answers + at, &all[at].answered,
				 sizeof(all[at].answered)))
			error = -EFAULT;
out:
	kvfree(all);
	return error;
}

static const struct file_operations asker_operations = {
	.owner = THIS_MODULE,
	.unlocked_ioctl = asker_ioctl,
};

static struct miscdevice asker_device = {
	.minor = MISC_DYNAMIC_MINOR,
	.name = "earlyriser-asker",
	.fops = &asker_operations,
	.mode = 0600,
};

module_misc_device(asker_device);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("earlyriser: asks for pages as KVM's worker does, for tests");
