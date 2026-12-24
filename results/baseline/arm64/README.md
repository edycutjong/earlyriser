# virtax's own module tests, on the unmodified module

What the module does before any change of ours. Later runs are held against `table.tsv`
(`checker/their-tests.sh --against results/baseline/arm64/table.tsv`).

| | |
|---|---|
| Module | virtax 0.1.20, commit `29f53836edd9`, built with virtax's test hooks; its source is `6a0ae414987d…`, the one virtax's own gate names for arm64 |
| Machine | Ubuntu 26.04.1 arm64 virtual machine, kernel 7.0.0-48-generic, 4 processors, 6 GB; no KVM inside |
| Date | 24 December 2026, 19:03 UTC; other programs ran on the host |
| Result | 92 tests ran: **90 passed, 2 failed**, in 797 s |

The two that failed:

| Test | In the whole run | Alone, 10 times | What it depends on |
|---|---|---|---|
| `away::with_the_file_full_the_module_answers_held_at_once_while_a_fault_waits_for_room` | failed | passed 10 | takes half a second without progress as "the file is full"; here there were 17,240,064 bytes of room left when it looked |
| `giving_up::giving_up_a_large_layer_mostly_put_away_holds_up_no_other_machines_work_in_the_module` | failed | passed 8, failed 2 | one duration must be less than a third of another |

So both depend on how fast the machine happens to be, and the second fails on this one now and then without any change of
ours. This is not a finding about virtax: its gate runs the suite on other machines, where all 92 pass.

`suite.log` is the whole output, `two-failures-alone.log` the 20 single runs, `kernel.log` the kernel's lines from the
moment the module was loaded: no warning, no oops, no blocked task. The lines "writing 1024 pages … failed (-5)" are made by
the tests themselves: they order the failure through a test hook.

Speeds on this machine say nothing about virtax's speed.
