# The module, checked

Runs of 25 December 2026 on the module as the patches here make it (virtax 0.1.20, commit `29f53836edd9`, and the
first eleven patches of `patches/series`: eight for the module, three for the Rust that speaks to it). They drive the module through its devices with test programs. **No virtax machine ran in
any of them**, and nothing here is a measurement of speed.

The patches are now for virtax 0.1.21. Its module and the module's tests are the same files as in 0.1.20 (`worker/kernel` has
no difference between the two releases), and so are these eleven patches, so the runs weren't repeated.

| | arm64 | x86-64 |
|---|---|---|
| Machine | a virtual machine on a laptop, 4 processors, 6 GB, no KVM | a rented server, 4 processors, 16 GB, KVM not used |
| Kernel | 7.0.0-48-generic | 7.0.0-1021-aws |
| Random schedules (`random.log`) | 20,404 in 2 hours, seeds from 200000 | 20,457 in 2 hours, seeds from 100000 |
| Wrong bytes | **0** | **0** |
| Threads stuck | 0 | 0 |
| Waits for a late page in it | 1,486,640 | 1,488,366 |
| Pages of an arriving layer put away in it | 1,812,001 | 1,892,773 |
| Mistakes made on purpose that the checker found (`planted.tsv`) | 6 of 6 | 6 of 6 |
| virtax's own tests (`their-suite/`) | 89 passed, 0 failed, 3 idle: as without our change | 88 passed, **1 failed**, 3 idle; see below |
| Our tests (`our-tests/`) | 9 of 9 | 9 of 9 |
| Every kind of caller at a late page (`late-paths.log`) | right | right |
| Killed readers and fillers, time limits (`kill.log`) | right | right |

`checker/run` and the runs of virtax's tests also fail when the module can't be unloaded, or when the kernel says
something a module must not cause; `planted.sh` doesn't look at that. Some pages are not compared in full: when three
writes meet in one part of a page, that part may hold anything (1,121 pages of the long run on arm64, 594 on x86-64).

```bash
tools/source.sh && tools/build-module.sh
checker/run random --schedules 10000 --minutes 120 --seed 200000     # both have to be reached
checker/planted.sh
checker/their-tests.sh --against results/baseline/arm64/table.tsv
checker/our-tests.sh
checker/run late-paths; checker/run kill; checker/run shared --early --minutes 3
```

All modules were made from the same patches (`built.txt`; the source differs between processors, as virtax's own does).
The checker still changed that day: the long runs were made with commits `5496e90` (x86-64) and `887db08` (arm64), the runs
on the debug kernel with `5364722` and, for the two mistakes, `34c4255`. The logs don't say so themselves.

A seed fixes what each thread does, not which of them comes first, so a run can't be repeated exactly.

## With KASAN and lockdep

`debug-kernel/`, on arm64, on Ubuntu's kernel source built with KASAN, lockdep and the checks for sleeping where that isn't
allowed (`tools/debug-kernel.sh`, `checker/debug-kernel.sh`). **Shorter than the runs above: 2,485 random schedules in 30
minutes**, `late-paths`, `kill`, and three minutes of `shared --early`. Neither had anything to say about our change, and
each reported the mistake made for it, in a run of its own (`planted-*.kernel.log`).

The run differs from the module as it ships, because lockdep has two things to say about virtax without any patch and is
off after the first: `as-released.kernel.log` and `as-released-nests-told.kernel.log`. The head of `checker/debug-kernel.sh`
says how they are kept out of the way and what that hides. It was not run on x86-64.

## A test of virtax's that fails on the server, with our patches and without

`removal::nothing_is_left_once_everything_is_removed` asks that the machine's free memory falls by less than 256 MiB.
In whole runs of the suite on the server it failed in 3 of 4 with our patches (`x86-64/their-suite/`, and
`on-the-way/their-suite-x86-64-…`) and in 0 of 2 without (`x86-64/their-suite-stock/`, `on-the-way/their-suite-stock-…`).
Run alone, in turns,
it failed in 3 of 12 with our patches and in 3 of 12 without.

It is no leak. Linux keeps free pages in a list for each processor and doesn't count them as free memory, and on this
server those lists grow to more than 1 GB while the test runs. In the last 12 of those runs we added them, after the module was
unloaded: free memory and the lists together were between 14,683 and 14,685 MiB every time, with either module (`x86-64/free-memory.txt`).

Five more tests of virtax's ask for memory of the module's that may be executed. The server mounts `/dev` with `noexec`,
so they failed there with the unmodified module too (`…-noexec/`). In our run of that kind a sixth test failed after them,
over regions it hadn't made; with `/dev` as the tests want it, it has passed every time. `checker/their-tests.sh` now gives the suite its own view of `/dev`.

## A page put away can be missed by virtax as it was released

virtax 0.1.20 looks up a page's entry twice, and 0.1.21 has the same code. When another machine brings the page back between the two, the page is taken
for one the layer doesn't have, and the machine reads the layer below. Our first patch looks once. Four machines read the
same page of a shared layer at the same moment, up to 5 minutes a seed (`stock/`), with
`checker/run shared --loads-only --minutes 5 --seed N`; `tools/source.sh --stock` leaves our patches out:

| Module | arm64 | x86-64 |
|---|---|---|
| virtax as released | wrong bytes with 8 of 8 seeds, after 3 to 59 seconds | wrong bytes with 2 of 8 seeds, after 165 and 230 seconds |
| with our first patch only | 0 wrong bytes, 8 seeds, 40 minutes | 0 wrong bytes, 8 seeds, 40 minutes |
| with all our patches | 0 wrong bytes, 8 seeds, 40 minutes | 0 wrong bytes, 8 seeds, 40 minutes |
| virtax as released, with a pause of up to a millisecond between the two lookups (`pause.diff`) | wrong bytes with 3 of 3 seeds, within seconds | wrong bytes with 3 of 3 seeds, within seconds |

On x86-64 it is rare without the pause, so there 8 clean runs with the patch would not prove much; the arm64 runs do.
We have not seen it in a running virtax machine. virtax has fixed it on its own since, after 0.1.21:
[boxd-sh/virtax#2316](https://github.com/boxd-sh/virtax/pull/2316), 26 December 2026.

## What went wrong on the way

`on-the-way/` has the logs of the second and the third.

- **An error for a page that was there.** When a layer was given up at the very moment a page landed, whoever needed
  the page could get an error: an error, and not other bytes. Found because a mistake made on purpose showed in a way it shouldn't; fixed,
  and now a mistake of its own (`checker/planted/6-…`). All runs above are of the module after that.
- **"Wrong bytes" that were not** (`seed-1763-…`, debug kernel). One word had its first byte from before a write and the
  rest from after. Linux does that itself when a copy in a system call finds its page unmapped: `checker/torn/torn.c`
  shows it with no module at all, on both machines (`torn.txt`). The checker now asks this of every byte instead of every word.
  The kernel's log of that run has a lockdep warning too. It is the second of the two about virtax itself: that run had
  put only one of the module's files on a file system of its own.
- **A schedule without an end** (`seed-101356-…`). A layer handed in the old way, larger than what may stay in memory, is
  refused for ever: nothing wakes put-away when its handle is closed. By its code virtax as released does the same; we
  didn't run that. Our module wakes it for layers whose pages were declared. The checker no longer makes such schedules.
