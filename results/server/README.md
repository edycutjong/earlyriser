# Timed on a server of its own

**26 and 27 December 2026 (UTC), virtax 0.1.21, x86-64.** How long after a wake is asked for a hibernated machine gives its
first answer, with virtax as released and with Early Riser. One server, one disk, one machine at a time.

## A small request

A machine with 8 GiB of filled memory is asked for one small page.

| 8 GiB, medians [lowest to highest] | Runs counted | First answer | All of its memory is here |
|---|---|---|---|
| virtax | 16 | 67.8 s [67.6 to 68.5] | 67.8 s |
| Early Riser | 18 | **6.9 s** [6.6 to 7.4] | 67.9 s |
| Early Riser, with the record of an earlier wake | 17 | **1.8 s** [1.5 to 2.1] | 67.9 s |

About a second after the first answer 12.6 % of the pages virtax had saved were here (median), and 5.2 % with the record. All of it is here no
sooner than with virtax. Every value: [`web8/table.md`](web8/table.md), [`web8/runs.tsv`](web8/runs.tsv).

**The record is the easy case.** It was made by one earlier wake that got the same small request. A machine that does
something else than last time waits again; that was not timed.

**While the rest is coming** the same small request was sent again and again. Half of the answers took 11 ms or less; the
slowest of each counted run took 0.5 to 2.0 s, and 0.5 to 2.3 s with the record (`web8/*-ours.log`, `web8/*-record.log`).

## A request that reads all of memory

The other end: the first answer needs every page of the same 8 GiB.

| 8 GiB, medians [lowest to highest] | Runs counted | First answer | All of its memory is here |
|---|---|---|---|
| virtax | 18 | 99.6 s [99.3 to 100.4] | **67.8 s** |
| Early Riser | 17 | **88.8 s** [88.4 to 89.6] | before the answer; not timed |

The answer comes 10.8 s sooner, 11 %, because the machine reads while the rest is still coming. Every value:
[`all8/table.md`](all8/table.md), [`all8/runs.tsv`](all8/runs.tsv).

**`all_here_s` in those two files is no measurement for Early Riser.** The script looks at what has arrived only after the answer,
and by then all of it was here in every run. The disk's log shows the reading ending at about the same time with both, some
70 s after the wake (`all8/iostat.log.gz`, a line every 5 s).

## Were the pages right?

- After each of the 100 timed runs, 60 of them with Early Riser and 40 with virtax alone, the machine read all of its 2,097,152
  test pages: **0 wrong**.
- 80 more wakes of Early Riser read random pages, a second at a time, until all memory had come: 7,101,907 reads in all, the
  last second's partly after the end. Then every page once: **0 wrong**, and no caller was turned away ([`web8-checked/checked.tsv`](web8-checked/checked.tsv)).

## How it was done

`bench/prepare.sh` made the machine and saved virtax's whole state; `bench/first-answer.sh` put that state back before every
run, emptied the page cache, and woke the machine with `vx machine wake`. The clock starts there and stops when the machine's
answer to `vx machine exec` is back. 20 runs a side, in shuffled order (seed 1).

- **Server:** an Amazon EC2 `m8i.xlarge`, 4 processors, 15.3 GiB. It is a virtual machine itself, so the virtax machine is nested.
- **Disk:** 130 to 142 MiB/s in 1 MiB reads ([`web8/environment.txt`](web8/environment.txt)). That is slow for a disk, and what Early Riser saves is
  waiting for the disk: with a faster one there is less to save. No other disk was tried.
- **Patches:** commit `0f02e04`. They have not changed since.

## Left out of the medians

A run counts only when it began cold: the module holds nothing, no copy of a layer is on the worker's disk, and none of the pool is in the page
cache. The script checks that before each wake. Nine runs of 60 and five of 40 failed the check:

| | virtax | Early Riser | with the record |
|---|---|---|---|
| Small request | 4, 6, 7, 9 | 1, 15 | 2, 6, 15 |
| All of memory | 1, 19 | 8, 9, 14 | not run |

They are in `runs.tsv`, and they change little: with them the medians are 67.8, 7.0 and 1.8 s, and 99.7 and 88.8 s.

## Other sizes, virtax alone

Three runs each: 9.7 to 9.8 s with 1 GiB of filled memory, 34.8 to 34.9 s with 4 GiB, 68.1 and 68.5 s with 8 GiB (the third was
not cold). Files: `probe-web1/`, `probe-web4/`, `probe-web8/`. Early Riser was not timed in series at 1 and 4 GiB.

## What has no number

- **A wake by a request to the machine's host name**, as a visitor would send it. The request was made on the server
  itself and got "could not connect". We think that is our set-up and not virtax, and did not get it working. `probe-web8-host/`
  and `hosttry/` hold the failed tries; `web8-host/` has no wake.
- **Early Riser with its setting off**, a database, several machines at once, arm64, a server that is not itself virtual.
- **virtax 0.1.22 and 0.1.23**, which came out on 26 and 27 December.

`check-server/` and `small/` are tries of the scripts before the series. In all files the server's own name was replaced by
`server`; the three longest logs of the disk are packed (`iostat.log.gz`).
