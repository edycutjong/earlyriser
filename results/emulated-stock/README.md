# Unmodified virtax on an emulated processor

EMULATED: behaviour only; nothing virtax does is timed. virtax 0.1.20 as released, on an x86-64 Ubuntu 26.04 machine (kernel
7.0.0-48-generic) whose processor QEMU emulates in software on Apple silicon; `emulated/README.md` has the commands.
25 December 2026.

## What was seen

`sleep-and-wake.log` is one complete run of `emulated/sleep-and-wake.sh` with QEMU 11.2.0:

- After a machine hibernates, virtax's module holds none of its memory: 0 MiB, 0 layers, 0 regions, by its own count.
- Waking it reads its memory from the server's disk again, and the module holds it all by the time `vx` says the machine runs.
- The machine comes back with the same bytes and in the same boot, by a command and by a web request.

## Every try

x86-64 and virtax 0.1.20 unless said otherwise.

| QEMU | Processors | What happened | Log |
|---|---|---|---|
| 9.0.2, arm64 server, virtax 0.1.19 | not noted | QEMU aborted when the first machine started | `arm64.log` |
| 9.0.2 | 4 threads | one complete run; in a later run the server panicked | `panic-1.log` |
| 9.0.2 | 4 threads, server started again | the server panicked in the first sleep and wake | `panic-2.log` |
| 11.2.0 | 4 threads | 22 sleeps and wakes, each with the right bytes; after wake 23 the machine restarted itself and the command got no answer | `22-wakes.log` |
| 11.2.0 | 1 thread for all four | no machine: `vx machine create` ended without one. The script gives a command 5 minutes and hides its error, so that it was only too slow is our guess; the log has the error of the next command | `one-thread.log` |
| 11.2.0 | 4 threads, server started again | no answer from the machine after its first wake, then the server panicked | `no-answer.log`, `panic-3.log` |
| 11.2.0 | 4 threads, server started again | a complete run; the script didn't yet compare the memory after the web request | `sleep-and-wake-1.log` |
| 11.2.0 | 4 threads, server started again | the complete run described above | `sleep-and-wake.log` |
| 11.2.0 | 4 threads, server started again | the server panicked before the first sleep | `crash-4.log`, `panic-4.log` |
| 11.2.0 | 4 threads, server started again, the machine of the run before still there | the server panicked while a machine was made | `crash-5.log`, `panic-5.log` |
| 11.2.0 | 4 threads, server started again, the same machine still there | the server panicked soon after its own start | `panic-6.log` |

- The six panics are the same: `corrupted stack end detected inside scheduler`, in a thread of virtax's `vmm` that ran a
  virtual processor, as it ends. The cause isn't known. It may be the emulator, the kernel or virtax, and nothing here
  can tell which.
- No wake gave wrong bytes: it gave the right ones or no answer. In `22-wakes.log` the last cycle is headed `WRONG BYTES`
  because the script we used then printed that for an empty answer too; the error behind it is the answer it got.
- The complete run with 9.0.2 has no log left, and that the machine restarted itself after wake 23 was read in the
  journal of virtax's worker, which wasn't kept.
- The numbers after `up` are seconds of the emulated clock. They aren't speeds.
