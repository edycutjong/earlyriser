# What does not work, and what is not known

## Not measured

- No wake has been measured. Nothing here says how much sooner a machine answers, or that it does. Real machines have run with it only on shared runners of
  GitHub, x86-64, with 2 GiB of filled memory and few wakes ([logs](../results/live/README.md)). The times in those logs are no measurement.

## By design

From how it is built. Some of these come from reading the code and were not tried.

- **A request that reads all of memory** can't be faster than the disk. A machine whose first answer touches pages all
  over its memory waits for most of them.
- **Everything is here later than in virtax**, or may be: the pages waited for go first, and few others are read while
  somebody waits.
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
- **Bringing first what a machine used at its last wakes, on a real machine.** The storage server's tests cover it. The live
  run takes that record away before every wake, so there only the pages waited for went first.
- After the storage server was killed under a real machine, virtax's worker logged once each time that the machine's block
  `boot` "cannot be had back from the storage server". The machine went on, and its memory and the file that was checked
  were right. Whether virtax without our change logs the same was not tried.
- Many machines at once, and more than 2 GiB of filled memory, with virtax 0.1.21.
- A live move, an unplugged device or a resize while memory is arriving.
- A bucket pool.
