#!/usr/bin/env python3
"""What virtax's host module holds, by its own count: memory of machines, layers, regions.

Asks the module itself (the ioctl HELD of /dev/virtax-control) and changes
nothing. Run as root on a server with the module loaded.

usage: held.py [--json]
"""
import fcntl
import json
import struct
import sys
from pathlib import Path

FIELDS = ("in_memory", "put_away", "room", "layers", "regions")  # worker/kernel/src/abi.rs, struct Held: five u64
SIZE = 8 * len(FIELDS)
HELD = 3 << 30 | SIZE << 16 | ord("x") << 8 | 12  # _IOWR('x', 12, struct Held)
MIB = 1 << 20


def held():
    with open("/dev/virtax-control", "rb+", buffering=0) as control:
        answer = bytearray(SIZE)
        fcntl.ioctl(control, HELD, answer)
    return dict(zip(FIELDS, struct.unpack(f"={len(FIELDS)}Q", answer)))


def main():
    abi = Path("/sys/module/virtax_host/parameters/abi").read_text().strip()
    if abi not in ("2", "3"):  # stock, and ours: the same struct in both
        sys.exit(f"held.py knows ABI 2 and 3 of the module, and this one is {abi}")
    now = held()
    if sys.argv[1:] == ["--json"]:
        print(json.dumps(now))
    else:
        print(
            f"{now['in_memory'] / MIB:.1f} MiB in memory, {now['put_away'] / MIB:.1f} MiB put away, "
            f"{now['layers']} layers, {now['regions']} regions"
        )


if __name__ == "__main__":
    main()
