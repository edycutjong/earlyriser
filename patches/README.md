# Patches

Early Riser's changes to virtax, against the commit in `../virtax.version`.
`series` lists them in the order they apply. Each of the first twelve builds by
itself, and so does the last. From 0013 to 0016 the worker doesn't: the storage
server's half of the new messages, which builds, comes before the worker's.
`../tools/source.sh` fetches virtax and applies them.

A patch is under the licence of the files it changes, and virtax's module and
its Rust side are under different ones, so no patch changes files of both:

| Folder | May change | Licence |
|---|---|---|
| `module/` | the code that runs in the kernel: `worker/kernel/c`, `worker/kernel/zig`, `worker/kernel/Kbuild` | GPL-2.0-only |
| `storage/` | the storage server: `worker/storage` | PolyForm Noncommercial 1.0.0 with the Virtax Small Company Exception |
| `worker/` | the worker, the Rust that speaks to the module, and the one file its settings are read in: `worker/bin`, `worker/vmm`, `worker/kernel/src`, `worker/kernel/tests`, `cluster/src/configuration.rs` | PolyForm Noncommercial 1.0.0 with the Virtax Small Company Exception |

virtax offers two of the module's files, `abi.h` and `abi.zig`, under GPL-2.0-only or MIT; our changes to them are
GPL-2.0-only.

`../tools/patch-licences.py` checks these places, and the licences against virtax's own `REUSE.toml`.

The three parts work only as one set. The module's interface has another
number than stock's, which virtax's own programs refuse, and the worker and
the storage server, which are one program, speak a longer language with each
other. `[own] early_wake = true` in the worker's settings turns the early start
on. Without it the worker brings all of a machine's memory first, as virtax
does.
