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
**What it is not good for:** speed. Every instruction is translated in software. No time from here is quoted anywhere in
this repository.

**It is not stable.** Unmodified virtax ran, slept and woke here, and the emulated server also crashed, with QEMU 9.0.2 and
with 11.2.0. Every try is in [`results/emulated-stock`](../results/emulated-stock/README.md). So a crash here says nothing
about a change until unmodified virtax has been through the same, and a run without a crash is no proof.

All of it was on macOS, Apple silicon. An emulated arm64 server (`-cpu max`, QEMU 9.0.2) stopped with
`regime_is_user: code should not be reached` when the first virtax machine started.
