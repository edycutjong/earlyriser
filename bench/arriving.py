#!/usr/bin/env python3
"""How far the memory that comes in has come, by the module's own count (the ioctl ARRIVING of /dev/virtax-control).

Changes nothing. Run as root on a server with the patched module loaded.

usage: arriving.py [LAYER ...]          one line a layer: those not yet whole, and those named
       arriving.py --json [LAYER ...]   one JSON object with the sums over the same layers
"""
import ctypes
import errno
import fcntl
import json
import struct
import sys

# worker/kernel/src/abi.rs, struct Arriving: a layer's name, 21 numbers of 64 bits, 4 of 32 bits
NUMBERS = (
    "at total declared arrived held away waiting waits waited_ns longest_ns since_page_ms since_refused_ms "
    "without_filler_ms turned_away under met met_capacity met_count declared_runs declared_capacity declared_count"
).split()
LAYOUT = struct.Struct(f"=64s{len(NUMBERS)}Q4I")
ARRIVING = 3 << 30 | LAYOUT.size << 16 | ord("x") << 8 | 18  # _IOWR('x', 18, struct Arriving)
STAGES = ("filling", "known", "whole", "failed")
NO_SUCH_LAYER = 1


def ask(control, at=0, name=b""):
    """One layer as a dictionary: the one of this name, or with no name the `at`-th of those not yet whole. None when
    there is no such layer. The module counts in pages."""
    met = ctypes.create_string_buffer(64 * 72)  # room for 64 regions that met a page that never comes
    argument = bytearray(LAYOUT.size)
    numbers = dict.fromkeys(NUMBERS, 0)
    numbers.update(at=at, met=ctypes.addressof(met), met_capacity=64)
    LAYOUT.pack_into(argument, 0, name, *numbers.values(), 0, 0, 0, 0)
    try:
        fcntl.ioctl(control, ARRIVING, argument)
    except OSError as error:
        if error.errno != errno.ENOTTY:
            raise
        sys.exit("the loaded module has no such count: it is virtax's own, not the patched one")
    told, *values, state, reason, failure, _ = LAYOUT.unpack(argument)
    if failure == NO_SUCH_LAYER:
        return None
    if failure:
        sys.exit(f"the module answered ARRIVING with failure {failure}")
    layer = dict(zip(NUMBERS, values))
    layer.update(layer=told.rstrip(b"\0").decode(), stage=STAGES[state], reason=reason)
    return layer


def layers(names=()):
    """The layers not yet whole, and each layer of `names` that is here. By its place the module lists only the first
    kind; a layer that has become whole is still counted, but only when asked for by its name."""
    with open("/dev/virtax-control", "rb+", buffering=0) as control:
        seen = set()
        at = 0
        while (layer := ask(control, at=at)) is not None:
            seen.add(layer["layer"])
            yield layer | {"unfinished": True}
            at += 1
        for name in dict.fromkeys(names):
            if name not in seen and (layer := ask(control, name=name.encode())) is not None:
                yield layer | {"unfinished": False}


def sums(found):
    """One object for all the layers: what the bench reads."""
    keys = ("declared", "arrived", "waiting", "waits", "turned_away")
    total = {key: sum(layer[key] for layer in found) for key in keys}
    total["layers"] = len(found)
    total["unfinished"] = sum(layer["unfinished"] for layer in found)
    total["longest_ms"] = max((layer["longest_ns"] for layer in found), default=0) / 1e6
    total["failed"] = sum(layer["stage"] == "failed" for layer in found)
    return total


def main():
    if sys.argv[1:2] == ["--json"]:
        print(json.dumps(sums(list(layers(sys.argv[2:])))))
        return
    for layer in layers(sys.argv[1:]):
        print(
            f"{layer['layer']} {layer['stage']}: {layer['arrived']} of {layer['declared']} pages, {layer['waiting']} waiting, "
            f"{layer['waits']} waits, longest {layer['longest_ns'] / 1e6:.1f} ms, {layer['under']} regions over it"
        )


if __name__ == "__main__":
    main()
