# Early Riser

A sleeping [virtax](https://github.com/boxd-sh/virtax) machine has to load all its memory before it can answer.
Early Riser is a change to virtax that lets it answer before its memory has arrived.

**State: being built.** All three parts are written: the host module, the storage server and the worker. In the module,
a region of memory can be mapped over layers that have not all arrived. A program that needs a page that isn't there yet
waits for that page, and never gets an older one or zeros; when no storage server is handing pages in any more, it gets
an error after about a minute, and while one still is, it goes on waiting. Who can't wait gets an error at once: a look
from another process, and a caller that can't let go of its memory lock. The storage server brings first what is waited
for, then what the machine used at its last wakes, then the rest. When `early_wake = true` stands in the worker's
settings, it starts a machine as soon as the module knows which pages it will have, where it can; it doesn't unless you
set that. Where it can't, as with too little room in memory or a very long chain of layers, the machine waits for all of
its memory, as it does in virtax.

All of this is shown with tests, not yet with a published run of a virtax machine. How long a wake takes with it and
without it is still to be measured, so no number is given here.

What was checked, and what failed on the way: [`results/module/`](results/module/README.md) and
[`results/programs/`](results/programs/README.md). In short, 20,000 random schedules of the module in 2 hours on each of
arm64 and x86-64 without one wrong byte. virtax's own tests of the module come out on arm64 as before the change; on
x86-64 one of them fails now and then, with the change and without. Its tests of the storage server, the worker and the
cluster ran on arm64 only: four failed in the last whole runs, and each of those fails without the change too.

| Folder | What is in it |
|---|---|
| `patches/` | the change to virtax 0.1.21, one step a patch |
| `bench/` | `order.sh`: the storage server against the real module, what is read when and what a disk does while memory is late |
| `install/` | `off-is-stock.sh`: with the setting off, a wake brings nothing early; what is still not virtax's own is named in it |
| `checker/` | what tries to get a wrong byte out of the module, and the tests |
| `results/` | logs of the runs, with the commands |
| `emulated/` | unmodified virtax on a processor that QEMU emulates |

## Build and test the module

On an Ubuntu 26.04 machine you can lose (a mistake in a kernel module takes the machine down), x86-64 or arm64:

```bash
tools/toolchain.sh          # packages, kernel headers, Rust, Zig
tools/source.sh             # virtax 0.1.21 with the patches applied; --stock leaves them out
tools/build-module.sh       # virtax_host.ko and virtax's test program, in work/out
checker/their-tests.sh      # loads the module and runs virtax's own tests on it
checker/our-tests.sh        # the tests of the module that the patches add
checker/run random          # 100 random schedules, compared with a plain copy
bench/order.sh              # builds the storage server's tests and runs those that need the module
install/off-is-stock.sh     # builds the worker's tests and runs those for the setting off
```

These tests need no KVM: they show what the three parts do in tests, not that a virtax machine runs. The last two have
run on arm64 only. To see a virtax machine without a server there is `emulated/`: unmodified virtax on a processor that
QEMU emulates. That setup is slow and not stable, and good for behaviour only.

## Licences

Our own code is Apache-2.0, but for the small kernel module in `checker/asker/`, which is GPL-2.0-only. A patch is under
the licence of the virtax files it changes: GPL-2.0-only for the module, PolyForm Noncommercial 1.0.0 with the Virtax
Small Company Exception for the storage server and the worker. See `patches/README.md`, `REUSE.toml` and `NOTICE`.
