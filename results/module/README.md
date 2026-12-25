# The module, checked

Runs of 25 December 2026 on the module as the patches here make it (virtax 0.1.20, commit `29f53836edd9`, and the nine
patches of `patches/module/`). They drive the module through its devices with test programs. **No virtax machine ran in
any of them**, and nothing here is a measurement of speed.

| | arm64 | x86-64 |
|---|---|---|
| Machine | a virtual machine on a laptop, 4 processors, 6 GB, no KVM | a rented server, 4 processors, 16 GB, KVM there and not used |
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

Every run also checks that the module can be unloaded and that the kernel had nothing to say (`*.kernel.log`).

```bash
tools/source.sh && tools/build-module.sh
checker/run random --schedules 10000 --minutes 120 --seed 200000     # both have to be reached
checker/planted.sh
checker/their-tests.sh --against results/baseline/arm64/table.tsv
checker/our-tests.sh
checker/run late-paths; checker/run kill; checker/run shared --early --minutes 3
```

The module was the same in all of them (`built.txt`). The checker changed a little between the runs, in what it says and
counts: the long runs are of commits `5496e90` (x86-64) and `887db08` (arm64), the debug kernel's of `5364722` and, for the
two mistakes, `34c4255`. The eight arm64 runs of virtax as released are from the night before, with an older checker.

A seed fixes what each thread does, not which of them comes first, so a run can't be repeated exactly.

## With KASAN and lockdep

`debug-kernel/`, on arm64, on Ubuntu's kernel source built with KASAN, lockdep and the checks for sleeping where that isn't
allowed (`tools/debug-kernel.sh`, `checker/debug-kernel.sh`). **Shorter than the runs above: 2,485 random schedules in 30
minutes**, `late-paths`, `kill`, and three minutes of `shared --early`. Neither had anything to say about our change, and
each reported the mistake made for it (`planted-*.kernel.log`).

The run differs from the module as it ships, because lockdep has two things to say about virtax without any patch and is
off after the first: `as-released.kernel.log` and `as-released-nests-told.kernel.log`. The head of `checker/debug-kernel.sh`
says how they are kept out of the way and what that hides. It was not run on x86-64.

## A test of virtax's that fails on the server, with our patches and without

`removal::nothing_is_left_once_everything_is_removed` asks that the machine's free memory falls by less than 256 MiB.
In whole runs of the suite on the server it failed in 3 of 4 with our patches and in 0 of 2 without. Run alone, in turns,
it failed in 3 of 12 with our patches and in 3 of 12 without.

It is no leak. Linux keeps free pages in a list for each processor and doesn't count them as free memory, and on this
server those lists grow to more than 1 GB while the test runs. In the last 12 of those runs we added them: free memory and
the lists together were between 14,683 and 14,685 MiB after every single one, with either module (`x86-64/free-memory.txt`).

Five more tests of virtax's ask for memory of the module's that may be executed. The server mounts `/dev` with `noexec`,
so they failed there with the unmodified module too. `checker/their-tests.sh` now gives the suite its own view of `/dev`.

## A page put away can be missed by virtax as it was released

virtax 0.1.20 looks up a page's entry twice. When another machine brings the page back between the two, the page is taken
for one the layer doesn't have, and the machine reads the layer below. Our first patch looks once. Four machines read the
same page of a shared layer at the same moment, up to 5 minutes a seed (`stock/`):

| Module | arm64 | x86-64 |
|---|---|---|
| virtax as released | wrong bytes with 8 of 8 seeds, after 6 to 75 seconds | wrong bytes with 2 of 8 seeds, after 165 and 230 seconds |
| with our first patch only | 0 wrong bytes, 8 seeds, 40 minutes | 0 wrong bytes, 8 seeds, 40 minutes |
| with all our patches | 0 wrong bytes, 8 seeds, 40 minutes | 0 wrong bytes, 8 seeds, 40 minutes |

With a pause of a millisecond between the two lookups it shows on both within seconds (mistake 5 in `planted.tsv`). We
have not seen it in a running virtax machine.

## What went wrong on the way

`on-the-way/` has the logs.

- **An error for a page that was there.** When a layer was given up at the very moment a page landed, whoever waited for
  the page could get an error. Never wrong bytes. Found because a mistake made on purpose showed in a way it shouldn't; fixed,
  and now a mistake of its own (`checker/planted/6-…`). All runs above are of the module after that.
- **"Wrong bytes" that were not** (`seed-1763-…`, debug kernel). One word had its first byte from before a write and the
  rest from after. Linux does that itself when a copy in a system call finds its page unmapped: `checker/torn/torn.c`
  shows it with no module at all, on both machines (`torn.txt`). The checker now asks this of every byte instead of every word.
- **A schedule without an end** (`seed-101356-…`). A layer handed in the old way, larger than what may stay in memory, is
  refused for ever, in virtax as released too. The checker no longer makes such schedules.
