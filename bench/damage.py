#!/usr/bin/env python3
"""Damages one MiB of a sleeping machine's memory in a pool file, on purpose: for bench/damaged-piece.sh, on a copy.

usage: damage.py hashes POOL OUT      one line "MiB hash" for every MiB of the file that is not all zeros
       damage.py changed BEFORE AFTER the MiB numbers whose content differs, one a line
       damage.py middle LIST          the middle MiB of the longest run of consecutive numbers in LIST
       damage.py longest LIST         that run: its first MiB and how many
       damage.py flip POOL MiB        inverts 64 bytes in the middle of that MiB
"""
import errno
import hashlib
import os
import sys

MIB = 1 << 20


def hashes(path):
    """(MiB, hash) for each MiB that is not all zeros, skipping holes without reading them."""
    with open(path, "rb") as file:
        size = os.fstat(file.fileno()).st_size
        at = 0
        while at < size:
            try:
                data = os.lseek(file.fileno(), at, os.SEEK_DATA)
            except OSError as error:
                if error.errno == errno.ENXIO:  # only a hole is left
                    return
                raise
            number = data // MIB
            file.seek(number * MIB)
            content = file.read(MIB)
            if content.count(0) != len(content):  # some file systems call a hole data: nothing but zeros is nothing
                yield number, hashlib.sha1(content).hexdigest()
            at = (number + 1) * MIB


def changed(before, after):
    return sorted(number for number, digest in after.items() if before.get(number) != digest)


def longest(numbers):
    """The longest run of consecutive numbers, in order."""
    runs = []
    for number in sorted(numbers):
        if runs and runs[-1][-1] == number - 1:
            runs[-1].append(number)
        else:
            runs.append([number])
    if not runs:
        raise SystemExit("no MiB in the list")
    return max(runs, key=len)


def middle(numbers):
    """The middle of the longest run of consecutive numbers."""
    run = longest(numbers)
    return run[len(run) // 2]


def read(path):
    with open(path) as file:
        return {int(line.split()[0]): line.split()[1] for line in file}


def flip(path, number):
    with open(path, "r+b") as file:
        file.seek(number * MIB + MIB // 2)
        data = file.read(64)
        file.seek(number * MIB + MIB // 2)
        file.write(bytes(byte ^ 0xFF for byte in data))


def main():
    match sys.argv[1:]:
        case ["hashes", pool, out]:
            with open(out, "w") as file:
                file.writelines(f"{number} {digest}\n" for number, digest in hashes(pool))
        case ["changed", before, after]:
            print("\n".join(map(str, changed(read(before), read(after)))))
        case ["middle", listed]:
            with open(listed) as file:
                print(middle(int(line) for line in file if line.strip()))
        case ["longest", listed]:
            with open(listed) as file:
                run = longest(int(line) for line in file if line.strip())
            print(run[0], len(run))
        case ["flip", pool, number]:
            flip(pool, int(number))
        case _:
            raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
