#!/usr/bin/env python3
"""How far the memory that comes in has come, by the module's own count (the ioctl ARRIVING of /dev/virtax-control).

Changes nothing. Run as root on a server with the patched module loaded.

usage: arriving.py [--json]     one line a layer, or one JSON object with the sums over all layers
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


def layers():
    """Every layer that is handed in, as dictionaries. The module counts in pages."""
    with open("/dev/virtax-control", "rb+", buffering=0) as control:
        at = 0
        while True:
            met = ctypes.create_string_buffer(64 * 72)  # room for 64 regions that met a page that never comes
            argument = bytearray(LAYOUT.size)
            numbers = dict.fromkeys(NUMBERS, 0)
            numbers.update(at=at, met=ctypes.addressof(met), met_capacity=64)
            LAYOUT.pack_into(argument, 0, b"", *numbers.values(), 0, 0, 0, 0)
            try:
                fcntl.ioctl(control, ARRIVING, argument)
            except OSError as error:
                if error.errno != errno.ENOTTY:
                    raise
                sys.exit("the loaded module has no such count: it is virtax's own, not the patched one")
            name, *values, state, reason, failure, _ = LAYOUT.unpack(argument)
            if failure == NO_SUCH_LAYER:
                return
            if failure:
                sys.exit(f"the module answered ARRIVING with failure {failure}")
            layer = dict(zip(NUMBERS, values))
            layer.update(layer=name.rstrip(b"\0").decode(), stage=STAGES[state], reason=reason)
            yield layer
            at += 1


def main():
    found = list(layers())
    if sys.argv[1:] == ["--json"]:
        total = {key: sum(layer[key] for layer in found) for key in ("declared", "arrived", "waiting", "waits", "turned_away")}
        total["layers"] = len(found)
        total["longest_ms"] = max((layer["longest_ns"] for layer in found), default=0) / 1e6
        total["failed"] = sum(layer["stage"] == "failed" for layer in found)
        print(json.dumps(total))
        return
    for layer in found:
        print(
            f"{layer['layer']} {layer['stage']}: {layer['arrived']} of {layer['declared']} pages, {layer['waiting']} waiting, "
            f"{layer['waits']} waits, longest {layer['longest_ns'] / 1e6:.1f} ms, {layer['under']} regions over it"
        )


if __name__ == "__main__":
    main()
