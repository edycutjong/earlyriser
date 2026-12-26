# What every series does between its wakes, run once with no machine

`EARLYRISER_BENCH_SERVER=yes bench/check-server.sh` on the arm64 virtual machine of [`results/install/`](../install/README.md)
(stock virtax 0.1.21, no KVM): save virtax's state and put it back, switch between virtax's own set and ours, drop the
caches and check that they are empty, ask the module, and put virtax's own back. It all worked
([log](check-server-arm64.log)). **No wake is in it.** Wakes of a real virtax machine came later: [`results/live/`](../live/README.md).
