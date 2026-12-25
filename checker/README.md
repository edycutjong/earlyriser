# The checker

A wrong byte in a machine's memory is the worst thing Early Riser could do, so this came before the change itself.

The checker makes layers of memory, runs machines over them, and keeps a plain copy of what every byte has to be.
Every 8 bytes follow from the page's number, their place and the number of the write that put them there, and each part
of 1 KiB begins with both numbers, so a wrong part says where it came from. The checker speaks to the module through its
devices. It needs virtax's module, but no KVM and no virtax machine.

| Script | What it runs |
|---|---|
| `run random` | Schedules by chance. Fillers lay pages in any order, are killed and replaced; readers and writers come through mappings, system calls, direct disk reads and the module's own calls, and are killed too; meanwhile regions are frozen, forked and removed, layers merged and forgotten, pages put away. A seed makes the same schedule again |
| `run late-paths` | Each kind of caller that can meet a page that hasn't come yet, one at a time |
| `run kill` | Readers, fillers and time limits that end while somebody waits. Takes about five minutes |
| `run shared` | Several machines bring the same page of a shared layer back at the same moment; `--early` for a layer that is still coming in |
| `planted.sh` | The checker on modules with a mistake made on purpose (`planted/`): it has to find each, and again from the seed, where the module without the mistake has to be clean |
| `lookups.sh` | Finds every place in the module that asks a layer's store itself, and fails when one is not on its list with a reason |
| `debug-kernel.sh` | The checker on a kernel with KASAN and lockdep, which also have to report a mistake each (`planted/debug/`). Lockdep has two things to say about virtax as it was released; the script says how it keeps them out of the way, and what that hides |
| `their-tests.sh` | virtax's own suite for its module |
| `our-tests.sh` | The tests our patches add to that suite |

`run` loads the module, runs the checker, unloads the module and reads the kernel's log. It fails when the checker
finds a wrong byte or a thread stuck for 30 seconds, when the module can't be unloaded, or when the kernel said
anything a module must not cause.

What a seed fixes is what every thread does. Which of them comes first is up to the machine, so a mistake that depends
on that may need the same seed several times: `run random --seed N --schedules 1 --times 200`.

`asker/` is a small module for tests only. It asks for pages the way KVM's own worker does, which nothing outside the
kernel can.
