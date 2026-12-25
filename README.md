# Early Riser

A sleeping [virtax](https://github.com/boxd-sh/virtax) machine has to load all its memory before it can answer.
Early Riser is a change to virtax that lets it answer before its memory has arrived.

**State: being built.** The host module part is here: a region of memory can be mapped over layers that have not all
arrived. A program that needs a page that isn't there yet waits for that page, and never gets an older one or zeros; when
nobody brings the page, it gets an error after a minute. Who can't wait gets an error at once: a look from another
process, and a caller that can't let go of its memory lock. This was tried with test programs. No virtax machine has run
on it yet, and until the storage server and the worker use it, which comes next, none wakes any faster.

What was checked, and what failed on the way: [`results/module/`](results/module/README.md). In short, 20,000 random
schedules in 2 hours on each of arm64 and x86-64 without one wrong byte, and virtax's own tests as before the change on
arm64. On x86-64 one of them fails now and then, with the change and without.

| Folder | What is in it |
|---|---|
| `patches/` | the change to virtax 0.1.20, one step a patch |
| `checker/` | what tries to get a wrong byte out of the module, and the tests |
| `results/` | logs of the runs, with the commands |
| `emulated/` | unmodified virtax on a processor that QEMU emulates |

## Build and test the module

On an Ubuntu 26.04 machine you can lose (a mistake in a kernel module takes the machine down), x86-64 or arm64:

```bash
tools/toolchain.sh          # packages, kernel headers, Rust, Zig
tools/source.sh             # virtax 0.1.20 with the patches applied; --stock leaves them out
tools/build-module.sh       # virtax_host.ko and virtax's test program, in work/out
checker/their-tests.sh      # loads the module and runs virtax's own tests on it
checker/our-tests.sh        # the tests the patches add
checker/run random          # 100 random schedules, compared with a plain copy
```

These tests need no KVM: they show what the module does with memory, not that a virtax machine runs. For that there is
`emulated/`: unmodified virtax on a processor that QEMU emulates. That setup is slow and not stable, and good for
behaviour only.

## Licences

Our own code is Apache-2.0. A patch is under the licence of the virtax files it changes: GPL-2.0-only for the module,
PolyForm Noncommercial 1.0.0 with the Virtax Small Company Exception for the storage server and the worker. See
`patches/README.md`, `REUSE.toml` and `NOTICE`.
