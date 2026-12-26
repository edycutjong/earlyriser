#!/usr/bin/env python3
"""Stands in for a running machine where none can run: makes, or removes, one region of memory in the host module,
which the module then counts as held, as it counts a machine's. Used by install/try.sh to see that the installer
refuses. Only on a server nobody uses.

usage (root): stand-in.py make            prints the region's name
              stand-in.py remove REGION
"""
import fcntl
import struct
import sys

NAME, CREATE, REMOVE = b"er-refusal-test", 8928, 72  # worker/kernel/src/abi.rs: struct sizes


def number(nr, size):
    return 3 << 30 | size << 16 | ord("x") << 8 | nr  # _IOWR('x', nr, size)


with open("/dev/virtax-control", "rb+", buffering=0) as control:
    if sys.argv[1] == "make":
        argument = bytearray(CREATE)
        struct.pack_into("=QII", argument, 0, 64 << 20, 0, 0)
        argument[16 + 4096:16 + 4096 + len(NAME)] = NAME  # own: after size, depth, failure and over[64]
        fcntl.ioctl(control, number(2, CREATE), argument)
        failure = struct.unpack_from("=I", argument, 12)[0]
        if failure:
            sys.exit(f"the module answered CREATE with failure {failure}")
        print(argument[16 + 4096 + 128 : 16 + 4096 + 192].rstrip(b"\0").decode())
    else:
        region = sys.argv[2].encode()
        argument = bytearray(REMOVE)
        argument[: len(region)] = region
        fcntl.ioctl(control, number(9, REMOVE), argument)
        if struct.unpack_from("=I", argument, 64)[0]:
            sys.exit("not removed")
