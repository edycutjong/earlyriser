# What does not work, and what is not known

## What the times don't tell

[The times](../results/server/README.md) are from one server, one machine of 8 GiB and one disk.

- **That disk is slow**, about 135 MiB/s. What Early Riser saves is waiting for the disk, so with a faster one there is less
  to save. No other disk was tried.
- **A wake by a request to the machine's host name** was not timed: on our server that request got "could
  not connect", we think because of our set-up. The machine was woken and asked with `vx`.
- **The record was timed with the same small request** that had made it.
- Early Riser was not timed with its setting off, with a database, or in series at sizes other than 8 GiB.
- The times in the logs of GitHub's shared runners ([logs](../results/live/README.md)) are no measurement.

## By design

From how it is built. Some of these come from reading the code and were not tried.

- **A request that reads all of memory** can't be faster than the disk. A machine whose first answer touches pages all
  over its memory waits for most of them. With 8 GiB it answered after 88.8 s, and with virtax after 99.6 s.
- **Everything is here later than in virtax**, or may be: the pages waited for go first, and few others are read while
  somebody waits. With a small request all memory was here after 67.9 s, and with virtax after 67.8 s.
- **A request can be slow while the rest is coming.** A small one that was sent again and again took 11 ms or less half of the
  time, and at its slowest, in each counted wake, 0.5 to 2.0 s (0.5 to 2.3 s with the record).
- **A damaged piece found after the start is a power cut** for the machines that need it. virtax finds it before the
  machine runs and leaves it asleep.
- **On arm64 a pause waits** for the page a processor is waiting for: KVM there does not let the wait be interrupted.
- **A long wait looks to the guest like a stopped processor.** Its own watchdogs may complain, and time jumps.
- **A delete while a disk request waits for a late page:** the machine's monitor goes at once, its memory is given back
  only when that page has come.
- **While the machine's worker is down**, a machine that meets a page which will never come spins without a reason
  shown, until the worker is back.
- **A move and a merge wait** until all memory is here.
- A look from outside (a debugger, `/proc/<pid>/mem`) at a page that is late gets an error.

## Installing

- The module, the storage server and the worker are one set for **one virtax release and one kernel**. After a kernel
  upgrade the worker does not start and says why: `install/return.sh` (if it says virtax's own module is not built for
  the new kernel, `sudo dkms autoinstall` first), then build and install again. A kernel upgrade was not tried.
- **`virtax-install up` does not take Early Riser away.** Run with the same release, it drains the worker, sees that
  the services run another program than its file, restarts them, and they come back with ours
  ([log](../results/install/virtax-install-up-arm64.log)).
- **Run `install/return.sh` before upgrading virtax.** Our programs are for one release: under another the two services
  refuse to start and say so. The upgrade itself, with Early Riser installed, was not tried.
- Building takes about 9 GiB of memory and swap at its peak ([measured](../results/install/README.md)).
- The install and the way back were tried on x86-64 between wakes ([log](../results/live/console.log)), and on arm64 on a
  server where no machine can run ([log](../results/install/try-arm64.log)): not with a machine running.
- `vx` lists a worker with our programs as built differently from the control node. It is: the settings' definition
  has one more field.
- Both ways, install and return, want a worker with no machines on it, as virtax wants for any change of its module.
  So does `--early-reads`. `--early-wake` restarts the worker alone, which virtax's unit does without ending machines;
  that was not tried with a machine running.

## Not tested

- virtax's own tests of the storage server, the worker and the cluster on x86-64, with 0.1.21. Those that the patches add
  run there in the `programs` workflow.
- A real virtax machine on arm64, or on a server that is not itself a virtual machine.
- **The record of what a machine used, when it then does something else.** On a real machine the record was tried only with
  the same small request each time ([one run](../results/live/README.md), [another](../results/server/README.md)).
- Many machines at once, and more than 8 GiB of filled memory, with virtax 0.1.21.
- virtax 0.1.22 and 0.1.23, which came out on 26 and 27 December 2026.
- A live move, an unplugged device or a resize while memory is arriving.
- A bucket pool.
