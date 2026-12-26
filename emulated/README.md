# virtax on a computer without KVM

Virtax needs Linux with KVM, which a laptop or a rented virtual server often doesn't have. These scripts start an x86-64
Ubuntu machine whose processor is emulated by QEMU, AMD's virtualization included. Inside it there is a `/dev/kvm`, and the
unmodified virtax release installs and runs machines.

```bash
emulated/machine.sh start      # downloads Ubuntu's image the first time; answers after a minute or two
emulated/install.sh            # virtax as its documentation installs it on one server; about ten minutes
emulated/sleep-and-wake.sh     # a machine runs a command, sleeps, wakes by a command, wakes by a web request
emulated/machine.sh stop
```

**What it is good for:** seeing what virtax does, and what a change to it does.
**What it is not good for:** speed. Every instruction is translated in software. The waits named above are for whoever
runs the scripts; nothing virtax does is timed here.

Our runs were with virtax 0.1.20, but for the one on an arm64 server, with 0.1.19. The scripts take the release named in
`virtax.version`, which is 0.1.21 since 26 December 2026; that one hasn't been tried here.

**This setup is not stable.** Unmodified virtax ran, slept and woke here, and the emulated server also crashed for a
reason we don't know, with QEMU 9.0.2 and
with 11.2.0. Every try is in [`results/emulated-stock`](../results/emulated-stock/README.md). So a crash here says nothing
about a change until unmodified virtax has been through the same, and a run without a crash is no proof.

All of it was on macOS, Apple silicon. An arm64 server can't be emulated this way so far: QEMU 9.0.2 itself aborted at an
assertion of its own (`regime_is_user: code should not be reached`) when the first machine started; the end of its output
is in `results/emulated-stock/arm64.log`.
