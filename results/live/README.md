# On real virtax machines

**26 December 2026 (UTC), virtax 0.1.21, x86-64.** One run of `bench/live.sh` on a runner of GitHub, by the workflow
`live`: [run 51931559999](https://github.com/edycutjong/earlyriser/actions/runs/51931559999), of commit
[`c2f20d6`](https://github.com/edycutjong/earlyriser/commit/c2f20d6f90a8dde99ee80b5592422bbce815c9ef) (`environment.txt` names the merge with `main` that GitHub makes for a pull request). virtax's
release is installed as its documentation says (`tools/one-server.sh`), then Early Riser over it. One machine with 2 GiB
of pages that can be checked sleeps and wakes.

| What | Result | Log |
|---|---|---|
| Cold wakes: virtax 3, ours with the setting off 3, ours with it on 3; then every one of the 524,288 test pages is read | 0 wrong pages in 9 of 9; all 3 with the setting on started early | `wakes/runs.tsv`, `wakes/*-*.log` |
| Wakes of ours that read pages while the rest was arriving, then all of them | 0 wrong pages in 3 of 3 | `wakes/checked.tsv` |
| The machine stopped by force: virtax 1; ours 3 while memory was arriving, and 1 with all of it here | 5 of 5: stopped, and the module held nothing after it | `forced-stops.tsv`, `console.log` |
| The storage server killed (`SIGKILL`) with 162,814 and 158,462 of 579,070 pages here and a processor waiting | 2 of 2: the machine went on, all memory came, 0 wrong pages, and a 64 MiB file of the machine read back the same (perhaps from the machine's own cache) | `killed/` |
| The kernel's log, from the load of the module on | no bug, warning or stall | `kernel-since-module.log` |

At the first answer of the three early wakes, 26.5 to 29.3 % of the pages virtax had saved were here (`wakes/table.md`).

## The times in these logs are not a measurement

The runner is a virtual machine shared with others, its disk is not ours to know, the virtax machine is nested in it, and
there are 3 wakes a side. They are in the logs because the scripts write them. In the first run below, with an earlier version of the script and on
another runner virtax's own wakes answered after 3.5 to 4.2 s, and here after 5.7 s.

## Which page came when

`watched/` has one more wake of ours and one of virtax's, that no table counts: `bench/watch-pages.py` asked the module
again and again which pages it held. `ours.jsonl` and `stock.jsonl` have the pages, the `-marks` files when the wake was
asked for and when the machine answered, on the same clock. `ours-waited.log` has the lines of the storage server's log
about the pieces somebody waited for. Asking costs time inside the module.

## Two terminals

`casts/` has two terminal sessions of [run 51942521155](https://github.com/edycutjong/earlyriser/actions/runs/51942521155), recorded with
asciinema by `bench/record/session.sh`: the commands are typed by a script and run for real. `asciinema play wake.cast` shows one.

- `wake.cast`: a cold wake. The machine answers with 181,574 of 579,398 pages here; later all test pages are read, 0 wrong.
- `kill.cast`: the storage server killed while a page is waited for. 122,950 pages were here just before it, 125,254 a second later; systemd starts
  it again, the rest comes, and all test pages are read, 0 wrong.

The path of the script on the runner was taken out of the first line of each file. Nothing else was changed. That run did all of the checks
above again, and they passed: before the first answer 53 to 55 waits without the record, and none with it.

## Runs before this one

The first ([51924501840](https://github.com/edycutjong/earlyriser/actions/runs/51924501840)) passed, without the killed
storage server and the watched wakes. The second
([51927756531](https://github.com/edycutjong/earlyriser/actions/runs/51927756531)) is marked failed: `bench/live.sh` took
a line the kernel writes at its start about the processor (`WARNING: See https://...`) for one about a module. Its wakes,
stops and kills had passed. Since then the log is read from the load of the module on.

Not here: the services' logs (5.4 MB) and the kernel's log before the module. GitHub keeps them with the run for 90 days.

## A second run: with the record of what the machine used

The run above takes that record away ahead of every wake: what went first there is what somebody waited for.
[Run 51937701288](https://github.com/edycutjong/earlyriser/actions/runs/51937701288), of commit
[`91f479b`](https://github.com/edycutjong/earlyriser/commit/91f479bdd50180b89dbfdc575e44a2db7b7fe00b), does all of the above again and adds three cold wakes that keep the record of one
earlier wake. All its checks passed too. Its wakes are in `record/wakes/`:

| Until the first answer | Times a processor waited for a page, each wake |
|---|---|
| Ours without the record | 51, 50, 49 |
| Ours with the record | 0, 0, 0 |

The machine did the same thing each time: it was asked for one small page. A machine that does something else than last
time waits again. Of the pages virtax had saved, 26.5 to 31.4 % were here at the first answer with the record.

**A line in virtax's log.** After each kill virtax's worker says that the machine's block `boot` "cannot be had back from
the storage server", and the machine goes on. In this run virtax's own storage server was killed too, under a machine
that virtax had woken without our change: the same line, once, and 0 wrong pages (`record/killed-stock.tsv`,
`record/boot-block.log`; the third line there is virtax's own).

## Do it again

Fork the repository, enable its workflows and start `live`. Or on an Ubuntu 26.04 machine with x86-64 and `/dev/kvm` that you can lose,
with a clone of this repository, sudo without a password, and 10 GiB of memory and swap:

```bash
install/build.sh
tools/one-server.sh && . ~/virtax/environment
sudo apt-get install -y fio sysstat jq
EARLYRISER_BENCH_SERVER=yes bench/live.sh
```
