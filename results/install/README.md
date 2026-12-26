# Install and go back, on a server with no KVM

All of it on one arm64 virtual machine on a Mac without nested virtualisation: Ubuntu 26.04, kernel 7.0.0-48-generic, 4
processors, 6 GB, virtax 0.1.21 installed by its own installer as a single node, not changed. **No machine can run
there**, so nothing here says how a wake behaves. `/dev/kvm` is an empty device node, only so that virtax's installer
starts.

| Log | Command | What it shows |
|---|---|---|
| `try-arm64.log` | `EARLYRISER_BENCH_SERVER=yes install/try.sh` | 17 steps of 17 as expected: the refusals, the install, the settings, the way back with every recorded virtax file unchanged, and once more |
| `virtax-install-up-arm64.log` | `virtax-install up` of the same release with Early Riser installed | it drains the worker and restarts the services, and they come back with our programs and module |

Stood in for in `try-arm64.log`, and said so in the log: a running machine (one region of memory made in the module by
`install/stand-in.py`), another virtax version and another kernel (the file that says which is edited for that step).

## Memory the build takes

`install/build.sh` on that machine, the last step being the release build of `virtax-worker` with full link-time
optimisation:

The kernel's lines and the figure are in [`build-memory-arm64.log`](build-memory-arm64.log).

| Memory and swap | What happened |
|---|---|
| 6 GB, no swap | the compiler was killed by the kernel (`anon-rss:5076156kB` of the 6 GB) |
| 6 GB and a 3 GiB swap file | killed again (`total-vm:11982272kB`) |
| 6 GB, 3 GiB swap file and 9 GiB of compressed swap in memory | built; the compiler reached 8766 MiB resident and swapped together, sampled every 2 s |

One build of each, on arm64. `install/build.sh` asks for 10 GiB free before it starts.
