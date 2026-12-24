# Patches

Early Riser's changes to virtax, against the commit in `../virtax.version`.
`series` lists them in the order they apply; every one of them builds.
`../tools/source.sh` fetches virtax and applies them.

A patch is under the licence of the files it changes, and virtax's module and
its Rust side are under different ones, so no patch changes files of both:

| Folder | May change | Licence |
|---|---|---|
| `module/` | the code that runs in the kernel: `worker/kernel/c`, `worker/kernel/zig`, `worker/kernel/Kbuild` | GPL-2.0-only |
| `storage/` | the storage server: `worker/storage` | PolyForm Noncommercial 1.0.0 with the Virtax Small Company Exception |
| `worker/` | the worker, and the Rust that speaks to the module: `worker/bin`, `worker/vmm`, `worker/kernel/src`, `worker/kernel/tests` | PolyForm Noncommercial 1.0.0 with the Virtax Small Company Exception |

`../tools/patch-licences.py` checks these places, and the licences against virtax's own `REUSE.toml`.
