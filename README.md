# Early Riser

A sleeping [virtax](https://github.com/boxd-sh/virtax) machine has to load all its memory before it can answer.
Early Riser is a change to virtax that lets it answer before its memory has arrived.

**State: being built.** What is here so far is the base: virtax pinned to one release, its host module built from
source, and virtax's own tests run on it unchanged, so that every later change has something to be compared with.
Nothing in `patches/` yet.

## Build and test the module

On an Ubuntu 26.04 machine you can lose (a mistake in a kernel module takes the machine down), x86-64 or arm64:

```bash
tools/toolchain.sh          # packages, kernel headers, Rust, Zig
tools/source.sh             # virtax 0.1.20 with the patches applied; --stock leaves them out
tools/build-module.sh       # virtax_host.ko and virtax's test program, in work/out
checker/their-tests.sh      # loads the module and runs virtax's own tests on it
```

These tests need no KVM: they show what the module does with memory, not that a virtax machine runs. For that there is
`emulated/`: unmodified virtax on a processor that QEMU emulates. That setup is slow and not stable, and good for
behaviour only.

## Licences

Our own code is Apache-2.0. A patch is under the licence of the virtax files it changes: GPL-2.0-only for the module,
PolyForm Noncommercial 1.0.0 with the Virtax Small Company Exception for the storage server and the worker. See
`patches/README.md`, `REUSE.toml` and `NOTICE`.
