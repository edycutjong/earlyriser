# The storage server and the worker, tested

Runs of 25 and 26 December 2026 (UTC) on virtax 0.1.21 with all patches of `patches/series`, on arm64: a virtual machine
on a laptop, 4 processors, 6 GB, no KVM. **No virtax machine ran in any of them**, and nothing here is a measurement of
speed.

| What | Result | Log |
|---|---|---|
| The storage server against the real host module (`bench/order.sh`) | 9 of 9 | `order/` |
| With the setting off (`install/off-is-stock.sh`): a wake brings nothing early and makes no early region; a worker started again goes on with what was coming in; the storage server asks for all memory until told | 3 of 3 | `off-is-stock.log` |
| The worker with the setting on, module and storage server played by the test | 13 of 13, and 3 of the record of used pages (the log has three more, of virtax's own, whose names match the filter) | `early-wake.log` |
| virtax's own tests of the storage server, with ours among them | 512 passed, 2 failed, 34 not run by default; see below | `storage-suite.log` |
| virtax's own tests of the worker, with ours among them | 998 passed, 1 failed, 14 not run by default; see below | `worker-suite.log` |
| virtax's own tests of the cluster, which has one new setting | 1,146 passed, 1 failed, 17 not run by default; see below | `cluster-suite.log` |

`suites.txt` says which commit each whole run was made on, and with which command.

## What plays what

In `order/` the module and the storage server's engine are the real ones. Three of its tests bring a layer from a pool
whose reads are slowed, so that there is an order to see; the test plays the worker, and its threads touch the memory as
processors would. They show that what ten threads wait for is read next, and once; that they go on before the rest is
here; that after a bring that was cut off the next one reads only what is missing; and that a damaged piece gives an
error and never its bytes. The other six give the storage server's disks a machine's memory in which the test itself
lays the late pages, or never does: a disk whose request waits for one holds up no other disk.

In the worker's tests the module and the storage server are stand-ins. No test puts all three together: that takes a
virtax machine.

## Tests that failed

Every test that failed in a whole run on 0.1.21 was run again by itself, 30 times on ours and 30 times on virtax 0.1.21
without patches, in turns, half of them with twelve busy loops beside it (`failed-here-and-on-stock.txt`). Five of the
six fail without our patches too: `ended::the_end_after_which_…` in most runs, the others now and then. The laptop had
other work at the same time; how much isn't in the logs. The logs of the runs before the fix below weren't kept.

The sixth, `last::a_worker_that_lost_a_machines_last_runs_it_once_it_is_sent_again`, was our mistake. It failed in both
whole runs of the worker's tests before the fix, one of them still on virtax 0.1.20. The worker asked the module
something between the moment it begins to answer calls and its first look at its machines, so a call right after a start
was told "not yet" for longer than by virtax. It asks before that now. The numbers in the file are from after the fix,
and so are the logs of the worker and the cluster; the storage server's code was the same before and after.

## With the setting off

`install/off-is-stock.sh` prints the one place that decides by the setting. What is not virtax's own with it off: the
module is ours, the worker asks it once at its start what is still coming in, and says on each connection to the storage
server whose memory is late (nobody's). Until it has said so the storage server asks before it touches a machine's
memory. Whether any of that can be measured hasn't been measured.
