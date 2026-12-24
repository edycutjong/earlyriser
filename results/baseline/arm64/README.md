# virtax's own module tests, on the unmodified module

What the module does before any change of ours. Later runs are held against `table.tsv`
(`checker/their-tests.sh --against results/baseline/arm64/table.tsv`).

| | |
|---|---|
| Module | virtax 0.1.20, commit `29f53836edd9`, built with virtax's test hooks; its source is the one virtax's own gate names for arm64 |
| Machine | an arm64 virtual machine on a laptop, 4 processors, 6 GB, Ubuntu 26.04.1; no KVM inside. `environment.txt` has the versions |
| Result | 92 tests: **89 passed, none failed, 3 were idle** |

Idle means that the suite counts the test as passed and it tested nothing: two are the other process of another test, and
one wants a running machine to be named, which there isn't here.

All of it is what `checker/their-tests.sh` left: `suite.log`, `table.tsv`, `environment.txt`, and `kernel.log`, the kernel's
lines from the moment the module was loaded: no warning, no oops, no blocked task. The lines "writing 1024 pages … failed
(-5)" are made by the tests themselves, which order the failure through a test hook.

## Two tests that can fail here without any change

An earlier run on the same machine, with other programs busy on the laptop, is in `earlier/`: 87 passed, 2 failed, 3 idle.
Each of the two was then run ten times alone:

| Test | Alone, 10 times | What it depends on |
|---|---|---|
| `away::with_the_file_full_the_module_answers_held_at_once_while_a_fault_waits_for_room` | passed 10 | takes half a second without progress as "the file is full"; when it failed there were 17,240,064 bytes of room left |
| `giving_up::giving_up_a_large_layer_mostly_put_away_holds_up_no_other_machines_work_in_the_module` | passed 8, failed 2 | one duration must be less than a third of another |

So a later failure of one of these is run again alone before it is called ours. It is no finding about virtax: its gate runs
the suite on other machines.

Speeds on this machine say nothing about virtax's speed.
