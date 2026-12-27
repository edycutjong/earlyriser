<div align="center">
  <img src="docs/icon.svg" alt="A house whose front door is lit while its windows are still dark" width="120">
  <h1>Early Riser</h1>
  <p><em>Lets a sleeping <a href="https://github.com/boxd-sh/virtax">virtax</a> machine answer before its memory has arrived</em></p>

  <a href="https://earlyriser.edycu.dev/demo/"><img src="docs/readme.gif" alt="Two houses stand for the memory of the same sleeping virtax machine. Each window is 3 MiB of it and lights up as saved pages arrive. At 25 % Early Riser's door opens: it has answered. virtax's door opens at 100 %. Then both sleep and wake again: in Early Riser's house one processor waits for a late page, which comes next. The order, not the speed. One recorded wake each, not among the counted ones." width="100%"></a>

  <a href="https://earlyriser.edycu.dev/demo/"><img src="https://img.shields.io/badge/Replay_it-Demo-22c55e?style=for-the-badge" alt="Replay it in your browser"></a>
  <a href="https://youtu.be/pTOpj8-aUDE"><img src="https://img.shields.io/badge/Watch-2:43-ef4444?style=for-the-badge&logo=youtube&logoColor=white" alt="Watch the video, 2 minutes 43 seconds"></a>
  <a href="https://virtax.dev/hackathon/"><img src="https://img.shields.io/badge/virtax-Holiday_Hackathon-8b5cf6?style=for-the-badge" alt="virtax Holiday Hackathon"></a>
  <a href="docs/how-it-works.md"><img src="https://img.shields.io/badge/How_it-works-06b6d4?style=for-the-badge" alt="How it works"></a>
  <a href="docs/limits.md"><img src="https://img.shields.io/badge/What_does-not-f59e0b?style=for-the-badge" alt="What does not work"></a>

  <a href="https://github.com/edycutjong/earlyriser/actions/workflows/ci.yml"><img src="https://github.com/edycutjong/earlyriser/actions/workflows/ci.yml/badge.svg" alt="ci"></a>
  <a href="https://github.com/edycutjong/earlyriser/actions/workflows/live.yml"><img src="https://github.com/edycutjong/earlyriser/actions/workflows/live.yml/badge.svg" alt="live"></a>
  <a href="https://github.com/edycutjong/earlyriser/actions/workflows/programs.yml"><img src="https://github.com/edycutjong/earlyriser/actions/workflows/programs.yml/badge.svg" alt="programs"></a>
  <a href="https://github.com/edycutjong/earlyriser/actions/workflows/security.yml"><img src="https://github.com/edycutjong/earlyriser/actions/workflows/security.yml/badge.svg" alt="security"></a>
  <a href="https://github.com/edycutjong/earlyriser/releases"><img src="https://img.shields.io/github/v/release/edycutjong/earlyriser?sort=semver&include_prereleases" alt="Release"></a>
  <img src="https://img.shields.io/badge/virtax-0.1.21-555?style=flat" alt="For virtax 0.1.21">
  <a href="https://dev.to/edycutjong/late-is-not-empty-the-bug-waiting-in-every-lazy-load-35lo"><img src="https://img.shields.io/badge/dev.to-Late_is_not_empty-0A0A0A?style=flat&logo=devdotto&logoColor=white" alt="The article: Late is not empty"></a>
  <a href="https://x.com/edycutjong/status/2136926554034954443"><img src="https://img.shields.io/badge/X-the_clip-000000?style=flat&logo=x&logoColor=white" alt="The clip on X"></a>
</div>

---

> **State: it runs on virtax 0.1.21.** A real machine sleeps and wakes with it in the [`live`](https://github.com/edycutjong/earlyriser/actions/workflows/live.yml)
> workflow. Its 524,288 test pages were compared after the wakes, and none was wrong ([the run and its logs](results/live/README.md)).
> On a server of its own, a machine with 8 GiB of filled memory answered a small request after **6.9 s instead of 67.8 s**, and
> after **1.8 s** with the record of an earlier wake that got the same request ([every run](results/server/README.md)).

| First answer after a cold wake, 8 GiB, medians | virtax | Early Riser | with the record |
|---|---|---|---|
| A small request | 67.8 s | **6.9 s** | **1.8 s** |
| A request that reads all of memory | 99.6 s | **88.8 s** | not run |

The first answer comes sooner, not the whole memory: with the small request all of it is here after 67.9 s, and with virtax
after 67.8 s. One server and one disk of about 135 MiB/s; with a faster disk there is less to gain.
The video was made before these times were measured.

## 📸 See it in Action

<img src="docs/terminal.gif" alt="Recorded terminal: a hibernated virtax machine is woken with Early Riser and answers 'here' with 181,574 of 579,398 pages in memory. Afterwards all 524,288 test pages are read: 0 wrong." width="100%">

A real virtax machine on a GitHub runner: it sleeps with nothing in memory, is woken, and answers while the rest is
still coming in ([the run and its recording](results/live/README.md)). In the [demo](https://earlyriser.edycu.dev/demo/) you can go through
two recorded wakes, kill the storage server in the middle of one, and see what would go wrong if a late page
counted as an empty one. The demo replays logs in your browser; no machine runs behind it.

## 💡 The Problem & Solution

### The Problem

A sleeping virtax machine has to load all its memory before it can answer.

### The Solution

Early Riser is a change to virtax's host module, its storage server and its worker:

- **The module** can map a region of memory over layers that have not all arrived. A program that needs a page that isn't
  there yet waits for that page, and never gets an older one or zeros. When no storage server is handing pages in any
  more, it gets an error after about a minute; while one still is, it goes on waiting. Who can't wait gets an error at
  once: a look from another process, and a caller that can't let go of its memory lock.
- **The storage server** brings first what is waited for, then what the machine used at its last wakes, then the rest.
- **The worker**, when `early_wake = true` stands in its settings, starts a machine as soon as the module knows which
  pages it will have, where it can. It doesn't unless you set that. Where it can't, as with too little room in memory or
  a very long chain of layers, the machine waits for all of its memory, as it does in virtax.

### What is new

Everything in this repository was made during the hackathon, from 24 December 2026 (UTC) on. virtax itself is not ours:
`tools/source.sh` fetches it, and `patches/` holds only what we change in it.

Running a machine before its memory is there is not a new idea. Firecracker and Cloud Hypervisor can load a snapshot on
demand, and the REAP paper recorded which pages a machine uses. Here it happens in virtax's own fault path, through the
layers that copies of a machine share.

## 🏗️ Architecture & Tech Stack

Looking for a page in a layer gives **here**, **not in this layer**, or **late**. virtax has the first two. Late ends the
search: it never goes on to an older layer and never becomes the zero page.

```mermaid
sequenceDiagram
    participant W as Worker
    participant S as Storage server
    participant H as Host module
    participant M as Machine
    W->>S: bring this machine's memory
    S->>H: which pages each layer will have
    H-->>W: the layers are known
    W->>M: starts the machine
    M->>H: touches a page that is late
    Note over M: only this processor waits
    H->>S: this page is waited for
    S->>H: that page first
    H->>M: the processor goes on
    S->>H: then those used before, then the rest
```

| Part | Language | Where |
|---|---|---|
| Host module | Zig and C | `patches/module/` |
| Storage server | Rust | `patches/storage/` |
| Worker | Rust | `patches/worker/` |
| Checker | Rust, and a small kernel module in C | `checker/` |
| Build, install, bench | Bash and Python | `tools/`, `install/`, `bench/` |

How it works, with links to the lines of the patches: [`docs/how-it-works.md`](docs/how-it-works.md).

## 📊 Engineering Rigor

### On real virtax machines

On a server of our own, 60 timed wakes with Early Riser and 80 more that read pages while memory was arriving: **0** wrong
pages ([the runs](results/server/README.md)).

And one run on a runner of GitHub, x86-64. None of this one is a measurement of speed.

| What was done to a machine with 2 GiB of pages that can be checked | Result |
|---|---|
| Woken cold 9 times: 3 by virtax, 3 by ours with the setting off, 3 by ours with it on | **0** wrong pages |
| Its pages read while the rest was still arriving, 3 times | **0** wrong pages |
| Stopped by force 4 times with ours, 3 of them while memory was arriving (and once with virtax's own) | the module held nothing after it |
| The storage server killed while the machine waited for memory, twice | the machine went on; **0** wrong pages |

In a second run three more wakes kept the record of what the machine had used before: it waited for **0** pages before
its first answer, and 49 to 51 times without the record ([both](results/live/README.md)).

**See it run:** two [recorded terminals](results/live/README.md#two-terminals), a wake and a killed storage server.

**Check it yourself:** the [run on GitHub](https://github.com/edycutjong/earlyriser/actions/runs/51931559999), its
[logs](results/live/README.md), and how to do it again: fork this repository, enable its workflows and start `live`. No server needed.

### The parts one by one

These runs drive the parts with test programs. No virtax machine ran in any of them.

| What was checked | arm64 | x86-64 |
|---|---|---|
| Random schedules of the module in 2 hours | 20,404 | 20,457 |
| Wrong bytes in them | **0** | **0** |
| Mistakes made on purpose that the checker found | 6 of 6 | 6 of 6 |
| virtax's own tests of the module | as before the change | one fails now and then, with the change and without |
| The tests of the module that the patches add | 9 of 9 | 9 of 9 |
| virtax's tests of the storage server, the worker and the cluster | four failed in the last whole runs; each fails without the change too | not run |

One of the six is not invented: virtax as released looks up a page's entry twice, and the checker got wrong bytes from
0.1.20, whose module 0.1.21 kept as it was ([runs](results/module/README.md#a-page-put-away-can-be-missed-by-virtax-as-it-was-released)). We have not seen it
in a running machine. virtax has fixed it on its own since ([#2316](https://github.com/boxd-sh/virtax/pull/2316)).

What was checked, and what failed on the way: [`results/module/`](results/module/README.md) and
[`results/programs/`](results/programs/README.md).

### Honest limits

The four that matter most; all of them are in [`docs/limits.md`](docs/limits.md).

1. The times are from one server with one disk, and that disk is slow. With a faster one there is less to gain. A wake by a
   request to the machine's host name has not been timed.
2. The whole memory is not here sooner. A request that reads all of it gains little.
3. A damaged piece found after the start is a power cut for the machines that need it. virtax finds it before the machine
   runs and leaves it asleep.
4. The set is for one virtax release and one kernel. Go back to virtax's own files before you upgrade either.

## 🚀 Getting Started

### Put it on a server, and go back

On a virtax 0.1.21 server with no machines running on it, Ubuntu 26.04, x86-64 or arm64 (tried on x86-64 with
virtax machines, and on arm64 on a server where no machine can run):

```bash
install/build.sh                     # tools, virtax's source, then all three parts; wants 10 GiB of memory and swap
install/install.sh --early-wake on   # puts them beside virtax's files, restarts, checks
install/return.sh                    # takes them away again and checks that virtax's own files are as they were
```

No file of virtax is edited or replaced: the module goes into its own folder that `depmod` is told to prefer, and the two
services are pointed at the other programs by a drop-in file. Running `install/install.sh --early-wake off` again only
changes the setting. Read [`docs/limits.md`](docs/limits.md#installing) before upgrading virtax or the kernel.
`install/try.sh` goes through all of it on a server nobody uses; its log from arm64 is in
[`results/install/`](results/install/README.md).

### Time it

The shell scripts in `bench/` change a server's state: they swap the set in and out and empty the page cache. All but
`order.sh`, which only loads the module and wants a machine you can lose, refuse to
run unless `EARLYRISER_BENCH_SERVER=yes` says this server is for that. `bench/live.sh` runs four of them one after
the other, with few wakes, to see that it works ([`results/live/`](results/live/README.md)). The long series, as we ran it:

```bash
export EARLYRISER_BENCH_SERVER=yes
# first, with no machine yet: saving and restoring the state, switching sides, the cold check
bench/check-server.sh
# a machine with 8 GiB of pages that can be checked, woken once before so that there is a record of what it used
bench/prepare.sh --machine web8 --workload web --gib 8 --record
# from hibernated to first answer: virtax, ours, ours with the record; 20 runs each, shuffled, cold
bench/first-answer.sh --name web8 --machine web8 --workload web --sides stock,ours,record
# the same machine, asked for something that reads all of its memory
bench/first-answer.sh --name all8 --machine web8 --workload all --sides stock,ours
# 80 wakes that read pages while memory arrives, and then every page
bench/first-answer.sh --name web8-checked --machine web8 --workload web --sides ours --runs 1 --check-only 80
```

Each script says at its top what it measures and how to call it. A script writes every single run to a file, and
`bench/table.py` makes the table from that file: how many runs, the median, the lowest, the highest and every value.
Our runs, and those left out: [`results/server/`](results/server/README.md).

## 🧪 Testing & CI

On an Ubuntu 26.04 machine you can lose (a mistake in a kernel module takes the machine down), x86-64 or arm64:

```bash
tools/toolchain.sh          # packages, kernel headers, Rust, Zig
tools/source.sh             # virtax 0.1.21 with the patches applied; --stock leaves them out
tools/programs-toolchain.sh # Go, nightly Rust and bpf-linker, for virtax's worker and storage server
tools/build-module.sh       # virtax_host.ko and virtax's test program, in work/out
checker/their-tests.sh      # loads the module and runs virtax's own tests on it
checker/our-tests.sh        # the tests of the module that the patches add
checker/run random          # 100 random schedules, compared with a plain copy
bench/order.sh              # builds the storage server's tests and runs those that need the module
install/off-is-stock.sh     # builds the worker's tests and runs those for the setting off
```

These tests need no KVM: they show what the three parts do in tests, not that a virtax machine runs: that is `bench/live.sh`. The test builds are large (seen while building; no log was kept): 8 GB of
free disk was not enough for all of them, and `install/off-is-stock.sh` ran out of memory on a 6 GB machine without
swap. Some of virtax's tests compare times and can fail on a busy
machine, with our change and without ([`results/baseline/arm64/`](results/baseline/arm64/README.md)). To see a virtax machine without a
server there is `emulated/`: unmodified virtax on a processor that QEMU emulates. That setup is slow and not stable, and good for behaviour only.

Six workflows, in [`.github/workflows/`](.github/workflows). `ci`, `programs` and the first job of `security` run `tools/ci.sh`, which works by hand too:

| Workflow | What it does |
|---|---|
| `ci` | lint, licences, whether each patch applies; builds and loads the module on x86-64 and arm64, runs a part of virtax's tests, ours, and 300 random schedules |
| `programs` | builds the storage server and the worker with the module as one set, and runs the tests that the patches add to those two |
| `live` | installs virtax's release and then Early Riser on the runner; a real machine sleeps, wakes, is stopped by force and loses its storage server; its test pages are compared after the wakes and after the server is killed |
| `security` | looks for secrets, addresses and home folders in the files, and for secrets in the whole history; static analysis of the Python, Rust, C and workflow files, not of the patches or the shell scripts |
| `release` | when `ci` has passed on `main`: the next [semantic version](.github/CONTRIBUTING.md#commit-messages-and-versions) from the commit messages (the first is v0.1.0), a tag, and a release with the changes, the patches and their checksum |
| `pages` | deploys this page, the documents and the results as a site |

## 📁 Project Structure

| Folder | What is in it |
|---|---|
| `patches/` | the change to virtax 0.1.21, one step a patch |
| `docs/` | how it works; what does not work |
| `demo/` | the [demo page](https://earlyriser.edycu.dev/demo/): recorded wakes, replayed in the browser |
| `install/` | put it on a server beside virtax's own files, and take it away again; `off-is-stock.sh`: with the setting off, a wake brings nothing early |
| `bench/` | the scripts that time and check wakes on a server; `order.sh`: what the storage server reads when, against the real module |
| `guest/` | the program that runs inside a measured machine, fills part of its memory with known pages and checks every byte of them |
| `checker/` | what tries to get a wrong byte out of the module, and the tests |
| `results/` | logs of the runs, with the commands |
| `emulated/` | unmodified virtax on a processor that QEMU emulates |

## 📄 License

Our own code is Apache-2.0, but for the small kernel module in `checker/asker/`, which is GPL-2.0-only. A patch is under
the licence of the virtax files it changes: GPL-2.0-only for the module, PolyForm Noncommercial 1.0.0 with the Virtax
Small Company Exception for the storage server and the worker. See `patches/README.md`, `REUSE.toml` and `NOTICE`.
