#!/usr/bin/env python3
"""Which pages of a waking machine's memory are here, and since when. Asks the module, several times a second, for the runs of pages each layer holds (the ioctl HOLDS, of virtax's
own module too) and writes down what is new. Changes nothing. bench/watch-wake.sh runs it, as root.

usage: sudo python3 bench/watch-pages.py --bench bench --out watch.jsonl [--every 0.05] [--pages N] [--layers LAYERS.json]

  --bench    the folder with arriving.py: the layout of the module's structs is taken from there
  --every    seconds between two looks, at least. Never closer than nine times what the last look cost: at most a tenth of one processor
  --pages    pages of the machine: (GiB filled + 1) * 262144 for the machines of bench/prepare.sh
  --layers   names and declared runs seen by an earlier watch are read from here, and new ones written to it

What it writes, one JSON object a line, clock = seconds since 1970, runs = [first page, how many]:
  {"pages": N}                                              once, with --pages
  {"clock": T, "layer": L, "declared": [[f, n], ...]}       a layer is there (again), and the pages it will have
  {"clock": T, "layer": L, "add": [[f, n], ...], "waiting": W}     pages that were not here at the look before
  {"clock": T, "layer": L, "gone": true}                    the module holds this layer no longer
  {"clock": T, "in_memory": BYTES}                          what the module holds in all, when it changed

virtax's own module lists no layer by itself: its layers are asked for by the names that a wake of ours has shown, or
that --layers holds. The saved state is put back before each run, so the names stay. A stock run before that has only in_memory.
A look costs time inside the module. So this never runs beside a series whose times are a measurement.
"""
import argparse, ctypes, errno, fcntl, json, os, signal, struct, sys, time

PAGE = 4096
HOLDS = struct.Struct('=64s3Q2I')                      # worker/kernel/zig/abi.zig, struct Holds
HELD = struct.Struct('=5Q')                            # struct Held: in_memory first
call = lambda number, size: 3 << 30 | size << 16 | ord('x') << 8 | number
RUN = 16                                               # struct Pages: from, size, both in bytes


class Module:
    def __init__(self, arriving, control, ioctl=fcntl.ioctl):
        self.a, self.control, self.ioctl, self.room = arriving, control, ioctl, 4096

    def runs(self, ask):
        """The runs an ioctl lists, as [first page, pages]. `ask(address, capacity)` gives how many there are, or None."""
        while True:
            buffer = ctypes.create_string_buffer(RUN * self.room)
            count = ask(ctypes.addressof(buffer), self.room)
            if count is None: return None
            if count <= self.room:
                flat = struct.unpack_from(f'={2 * count}Q', buffer)
                return [[flat[i] // PAGE, flat[i + 1] // PAGE] for i in range(0, 2 * count, 2)]
            self.room = count + count // 4

    def holds(self, name):
        def ask(address, capacity):
            b = bytearray(HOLDS.pack(name.encode(), address, capacity, 0, 0, 0))
            self.ioctl(self.control, call(8, HOLDS.size), b)
            *_, count, failure, _ = HOLDS.unpack(b)
            return None if failure else count
        return self.runs(ask)

    def arriving(self):
        """The layers of ours that are not whole: name -> how many callers wait. {} with virtax's own module."""
        out, at = {}, 0
        while True:
            values = dict.fromkeys(self.a.NUMBERS, 0); values['at'] = at
            b = bytearray(self.a.LAYOUT.size); self.a.LAYOUT.pack_into(b, 0, b'', *values.values(), 0, 0, 0, 0)
            try: self.ioctl(self.control, self.a.ARRIVING, b)
            except OSError as e:
                if e.errno in (errno.ENOTTY, errno.EINVAL): return {}
                raise
            name, *numbers, _, _, failure, _ = self.a.LAYOUT.unpack(b)
            if failure: return out
            out[name.rstrip(b'\0').decode()] = dict(zip(self.a.NUMBERS, numbers))['waiting']; at += 1

    def declared(self, name):
        def ask(address, capacity):
            values = dict.fromkeys(self.a.NUMBERS, 0); values.update(declared_runs=address, declared_capacity=capacity)
            b = bytearray(self.a.LAYOUT.size); self.a.LAYOUT.pack_into(b, 0, name.encode(), *values.values(), 0, 0, 0, 0)
            self.ioctl(self.control, self.a.ARRIVING, b)
            _, *numbers, _, _, failure, _ = self.a.LAYOUT.unpack(b)
            return None if failure else dict(zip(self.a.NUMBERS, numbers))['declared_count']
        return self.runs(ask)

    def in_memory(self):
        b = bytearray(HELD.size); self.ioctl(self.control, call(12, HELD.size), b); return HELD.unpack(b)[0]


def new_in(now, before):
    """The parts of the runs `now` that are not in `before`. Both sorted, neither overlapping itself."""
    out, j = [], 0
    for first, count in now:
        at, end = first, first + count
        while j < len(before) and before[j][0] + before[j][1] <= at: j += 1
        i = j
        while at < end:
            if i == len(before) or before[i][0] >= end: out.append([at, end - at]); break
            if before[i][0] > at: out.append([at, before[i][0] - at])
            at = max(at, before[i][0] + before[i][1]); i += 1
    return out


class Watch:
    def __init__(self, module, say, known=None):
        self.m, self.say, self.known, self.here, self.memory = module, say, dict(known or {}), {}, None

    def look(self, clock):
        waiting = self.m.arriving()
        for name in waiting:
            if name not in self.known: self.known[name] = self.m.declared(name) or []
        for name, declared in self.known.items():
            now = self.m.holds(name)
            if now is None:
                if name in self.here: del self.here[name]; self.say(clock=clock, layer=name, gone=True)
                continue
            if name not in self.here: self.here[name] = []; self.say(clock=clock, layer=name, declared=declared)
            add = new_in(now, self.here[name]); self.here[name] = now
            if add: self.say(clock=clock, layer=name, add=add, waiting=waiting.get(name, 0))
        memory = self.m.in_memory()
        if memory != self.memory: self.memory = memory; self.say(clock=clock, in_memory=memory)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--bench', required=True); ap.add_argument('--out', required=True); ap.add_argument('--every', type=float, default=.05)
    ap.add_argument('--pages', type=int); ap.add_argument('--layers')
    a = ap.parse_args(); sys.path.insert(0, a.bench); import arriving
    known = json.load(open(a.layers)) if a.layers and os.path.exists(a.layers) else {}
    out = open(a.out, 'a', buffering=1); stop = []
    say = lambda **line: out.write(json.dumps(line, separators=(',', ':')) + '\n')
    if a.pages: say(pages=a.pages)
    for s in (signal.SIGTERM, signal.SIGINT): signal.signal(s, lambda *_: stop.append(1))
    watch = None
    while not stop:
        began = time.monotonic()
        # The module is taken out and put in again between the sides, and /dev/virtax-control goes with it. So it is opened
        # for each look: held open, it would keep the module from being taken out.
        try:
            with open('/dev/virtax-control', 'rb+', buffering=0) as control:
                m = Module(arriving, control)
                if watch is None: watch = Watch(m, say, known)
                watch.m = m; watch.look(round(time.time(), 4))
        except FileNotFoundError: pass
        except OSError as e:
            if e.errno not in (errno.ENODEV, errno.ENXIO, errno.EBUSY, errno.EIO): raise
        cost = time.monotonic() - began; time.sleep(max(a.every - cost, 9 * cost, .001))
    if a.layers and watch: json.dump(watch.known, open(a.layers, 'w'))


if __name__ == '__main__': main()
