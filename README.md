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
without it is still to be measured, so no number is given here. How it works, with a link to the line for each rule:
[`docs/how-it-works.md`](docs/how-it-works.md). What does not work and what is not known:
[`docs/limits.md`](docs/limits.md).

What was checked, and what failed on the way: [`results/module/`](results/module/README.md) and
[`results/programs/`](results/programs/README.md). In short, 20,000 random schedules of the module in 2 hours on each of
arm64 and x86-64 without one wrong byte. virtax's own tests of the module come out on arm64 as before the change; on
x86-64 one of them fails now and then, with the change and without. Its tests of the storage server, the worker and the
cluster ran on arm64 only: four failed in the last whole runs, and each of those fails without the change too.

| Folder | What is in it |
|---|---|
| `patches/` | the change to virtax 0.1.21, one step a patch |
| `docs/` | how it works; what does not work |
| `install/` | put it on a server beside virtax's own files, and take it away again; `off-is-stock.sh`: with the setting off, a wake brings nothing early |
| `bench/` | the scripts that will time and check wakes on a server; `order.sh`: what the storage server reads when, against the real module |
| `guest/` | the program that runs inside a measured machine and checks every byte of its memory |
| `checker/` | what tries to get a wrong byte out of the module, and the tests |
| `results/` | logs of the runs, with the commands |
| `emulated/` | unmodified virtax on a processor that QEMU emulates |

## Build and test the module

On an Ubuntu 26.04 machine you can lose (a mistake in a kernel module takes the machine down), x86-64 or arm64:

```bash
tools/toolchain.sh          # packages, kernel headers, Rust, Zig
tools/programs-toolchain.sh # Go, nightly Rust and bpf-linker, for virtax's worker and storage server
tools/source.sh             # virtax 0.1.21 with the patches applied; --stock leaves them out
tools/build-module.sh       # virtax_host.ko and virtax's test program, in work/out
checker/their-tests.sh      # loads the module and runs virtax's own tests on it
checker/our-tests.sh        # the tests of the module that the patches add
checker/run random          # 100 random schedules, compared with a plain copy
bench/order.sh              # builds the storage server's tests and runs those that need the module
install/off-is-stock.sh     # builds the worker's tests and runs those for the setting off
```

These tests need no KVM: they show what the three parts do in tests, not that a virtax machine runs. The last two have
run on arm64 only. The test builds are large (seen while building; no log was kept): 8 GB of
free disk was not enough for all of them, and `install/off-is-stock.sh` ran out of memory on a 6 GB machine without
swap. Two tests in `giving_up` compare times and can fail on a busy machine. To see a virtax machine without a server there is `emulated/`: unmodified virtax on a processor that
QEMU emulates. That setup is slow and not stable, and good for behaviour only.

## Put it on a server, and go back

On a virtax 0.1.21 server with no machines running on it, Ubuntu 26.04, x86-64 or arm64:

```bash
tools/toolchain.sh && tools/programs-toolchain.sh
install/build.sh                     # the module, the storage server and the worker; wants 10 GiB of memory and swap
install/install.sh --early-wake on   # puts them beside virtax's files, restarts, checks
install/return.sh                    # takes them away again and checks that virtax's own files are as they were
```

No file of virtax is edited or replaced: the module goes into its own folder that `depmod` is told to prefer, and the two
services are pointed at the other programs by a drop-in file. Running `install/install.sh --early-wake off` again only
changes the setting. Read [`docs/limits.md`](docs/limits.md#installing) before upgrading virtax or the kernel.
`install/try.sh` goes through all of it on a server nobody uses; its log from arm64 is in
[`results/install/`](results/install/README.md).

## Time it

The scripts in `bench/` change a server's state: they swap the set in and out and empty the page cache. All but
`order.sh`, which only loads the module and wants a machine you can lose, refuse to
run unless `EARLYRISER_BENCH_SERVER=yes` says this server is for that. None of the wake scripts has been run against a
virtax machine yet; what they do between wakes has ([`results/bench-check/`](results/bench-check/README.md)).

```bash
export EARLYRISER_BENCH_SERVER=yes
# first, with no machine yet: saving and restoring the state, switching sides, the cold check
bench/check-server.sh
# a machine with 4 GiB of pages that can be checked, woken once before so that there is a record of what it used
bench/prepare.sh --machine web4 --workload web --gib 4 --record
# from hibernated to first answer: virtax, ours with the setting off, ours with it on; 20 runs each, shuffled, cold
bench/first-answer.sh --name web4 --machine web4 --workload web --sides stock,off,ours
```

Each script says at its top what it measures and how to call it. A script writes every single run to a file, and
`bench/table.py` makes the table from that file: how many runs, the median, the lowest, the highest and every value.

## Licences

Our own code is Apache-2.0, but for the small kernel module in `checker/asker/`, which is GPL-2.0-only. A patch is under
the licence of the virtax files it changes: GPL-2.0-only for the module, PolyForm Noncommercial 1.0.0 with the Virtax
Small Company Exception for the storage server and the worker. See `patches/README.md`, `REUSE.toml` and `NOTICE`.
