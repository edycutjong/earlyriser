# How it works

virtax puts a sleeping machine's memory in layers in its pool. To wake it, the storage server brings every layer whole
into the host module, and only then does the machine run. Early Riser lets it run as soon as the module knows **which
pages each layer will have**. A processor that needs a page that isn't there yet waits for that page, and the page
jumps the queue.

Every link below goes to a line of a patch in this repository. The patches apply to the virtax commit in
[`virtax.version`](../virtax.version).

## The three answers

Looking for a page in a layer gives **here**, **not in this layer**, or **late**. virtax has the first two, because it
never looks into a layer that isn't whole.

> **Late ends the search.** It never goes on to an older layer, and it never becomes the zero page. A read that can't
> be answered yet waits.

![A drawing: the search for a page passes a layer that doesn't have it and stops at a layer where the page is late. One processor waits, the others go on. The old copy in the oldest layer is never used.](late.gif)

- The list first: the storage server [declares](../patches/module/0002-module-say-which-pages-a-layer-will-have-before-they.patch#L52)
  every page the layer will have, one bit a page. From then on the layer is *known*.
- The one place that decides is [`look`](../patches/module/0005-module-looking-for-a-page-has-a-third-answer-late.patch#L54).
  It reads the layer's entry [once](../patches/module/0001-module-load-a-page-s-entry-once-in-a-look.patch#L178):
  stock reads it twice, and a page that moves between the two reads could be taken for absent.
  [`checker/lookups.sh`](../checker/lookups.sh) fails if anything else reads a layer's store to decide.
- In a known layer a page is [written once](../patches/module/0004-module-a-page-of-a-declared-layer-is-written-once.patch#L49):
  into a new page, laid only where none is. A running machine never sees a page change.
- A region may be made over known layers only through a
  [new call](../patches/module/0007-module-a-region-may-be-made-over-layers-still-arrivi.patch). The old call still
  refuses a layer that isn't whole.

## The wait

A waiter holds no lock of the module and not the process's memory lock, so forks, captures and other machines go on.
What a caller gets [depends on what it can do](../patches/module/0007-module-a-region-may-be-made-over-layers-still-arrivi.patch#L53):

| Who touches the page | What happens |
|---|---|
| a processor of the machine, or a program of virtax's | drops the lock, [sleeps](../patches/module/0006-module-a-place-to-wait-for-a-late-page-and-to-ask-wh.patch#L311) until the page is laid, faults again. Where the fault says a signal may end it, a pause or a kill ends the wait |
| KVM's first try, which may not wait | "come back later": the other processors and the guest's other tasks go on |
| KVM's asynchronous worker | waits [at most a second, then gets an error](../patches/module/0008-module-a-kernel-worker-is-not-served-a-page-while-a-.patch#L42): served, it would give every page the guest only reads its own copy, and it gets no kill signal |
| another process looking in (a debugger, `/proc`) | an error at once: it must not hold up the machine it looks at |
| a caller that can't let go of the memory lock | an error at once, counted and logged: waiting would hold up everybody behind that lock |

Many processors on one page are one read: the storage server asks the module which pages are waited for.

## The order

The storage server reads the pool in pieces of 1 MiB:
[what somebody waits for, then what the machine used at its last wakes, then the rest](../patches/storage/0013-storage-bring-a-layer-of-memory-while-machines-run-o.patch#L158).
While somebody waits, or did in the last second, no new piece of the rest is asked for while
[8 or more](../patches/storage/0013-storage-bring-a-layer-of-memory-while-machines-run-o.patch#L187) are on their way, for the whole server, so that a wanted piece is not queued behind everything else. The setting is
`early_reads`.

The worker [keeps what each machine used](../patches/worker/0017-worker-a-machine-may-run-while-its-memory-still-come.patch#L2080)
by the guest's page numbers, since layers get merged, and a page leaves the record after three wakes without use. A
missing or old record only makes a wake slower.

## The disks

The storage server is also the machine's disk, and it copies to and from guest memory. While a machine's memory may be
late, it [asks for every range first](../patches/storage/0012-storage-ask-for-a-machine-s-memory-before-it-is-touc.patch#L121),
with `MADV_POPULATE_READ` or `_WRITE`, before it takes any lock another machine needs. A request that meets a page
that will never come fails; the server does not get a signal that would end it.

## Failure

- **The storage server dies.** The layer and its pages stay, waiters go on waiting, and a new one brings only what is
  missing.
- **Nobody comes back.** After [60 s](../patches/module/0006-module-a-place-to-wait-for-a-late-page-and-to-ask-wh.patch#L152)
  without any storage server, while somebody waits, the layer is given up. While a storage server is handing the layer in, there is no limit:
  a slow disk is waited for, and the machine's status says how much has come.
- **A damaged piece** is [read once more, then the layer is given up](../patches/storage/0013-storage-bring-a-layer-of-memory-while-machines-run-o.patch#L950).
  The worker ends each machine that needs a missing page and reports it stopped, so its next start boots from its
  disks and never from the old memory.

For that machine this is a power cut. Stock virtax reads everything before the machine runs, so there a damaged piece
leaves it asleep and untouched.

## When it wakes as virtax does

With `early_wake` off (the default), and with it on in cases such as these: the layers don't fit in the room there is; the
machine's memory has 32 layers or more (half of the most, so that virtax can merge them after); a list of a layer's
pages can't be had before its bytes.

## While memory is still arriving

| Operation | |
|---|---|
| run a command, network, disks, pause, capture, hibernate, fork, delete | go on. On arm64 a pause waits for the page a processor is waiting for |
| move to another worker | [waits until all memory is here](../patches/worker/0017-worker-a-machine-may-run-while-its-memory-still-come.patch#L230), and says so |
| merge layers | leaves out layers still arriving |

This table is the design. Of its rows a [run on a real virtax machine](../results/live/README.md) has shown commands, and
disk reads and writes, going on while memory arrived. The others were not tried there; tests cover only parts of them.

See [limits](limits.md). What shows all this: [`results/module/`](../results/module/README.md) and
[`results/programs/`](../results/programs/README.md). Neither is a run of a virtax machine: that is [`results/live/`](../results/live/README.md).
