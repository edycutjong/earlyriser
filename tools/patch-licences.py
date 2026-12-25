#!/usr/bin/env python3
"""Checks that each patch changes only what its folder is for, under its licence.

virtax's own REUSE.toml says which licence a file is under. A patch in
patches/module/ may change only what is GPL-2.0-only (or that OR MIT), one in
patches/storage/ or patches/worker/ only what is under virtax's core licence,
each in the directories that patches/README.md names.

usage: tools/patch-licences.py [VIRTAX-SOURCE]
"""
import re
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CORE = "PolyForm-Noncommercial-1.0.0 AND LicenseRef-Virtax-Small-Company-Exception"
ALLOWED = {
    "module": {"GPL-2.0-only", "GPL-2.0-only OR MIT"},
    "storage": {CORE},
    "worker": {CORE},
}
PLACES = {
    "module": ("worker/kernel/c/", "worker/kernel/zig/", "worker/kernel/Kbuild"),
    "storage": ("worker/storage/",),
    "worker": (
        "worker/bin/",
        "worker/vmm/",
        "worker/kernel/src/",
        "worker/kernel/tests/",
        "cluster/src/configuration.rs",
    ),
}


def glob(pattern):
    """REUSE's globs: ** crosses directories, * does not."""
    words = {"**": ".*", "*": "[^/]*"}
    parts = re.split(r"(\*\*|\*)", pattern)
    return re.compile("".join(words.get(part, re.escape(part)) for part in parts) + r"\Z")


def licences(reuse):
    """A function that gives the licence of a path: the last entry that matches it wins."""
    entries = []
    for entry in tomllib.loads(reuse)["annotations"]:
        paths = entry["path"] if isinstance(entry["path"], list) else [entry["path"]]
        entries.append(([glob(path) for path in paths], entry.get("SPDX-License-Identifier")))

    def of(path):
        found = None
        for globs, licence in entries:
            if licence and any(pattern.match(path) for pattern in globs):
                found = licence
        return found

    return of


def changed(patch):
    """Every file a patch names, on either side."""
    names = set()
    for line in patch.splitlines():
        if match := re.match(r"diff --git a/(\S+) b/(\S+)$", line):
            names.update(match.groups())
    return sorted(names)


def problems(patches, listed, of):
    """What is wrong with the patches of a series, one line each."""
    wrong = []
    for name in listed:
        folder = name.split("/")[0]
        files = changed((patches / name).read_text())
        if not files:
            wrong.append(f"{name}: changes no file")
        for file in files:
            if of(file) not in ALLOWED.get(folder, set()):
                wrong.append(f"{name}: {file} is under {of(file)}, not the licence of patches/{folder}/")
            elif not file.startswith(PLACES.get(folder, ())):
                wrong.append(f"{name}: {file} is no place for a patch of patches/{folder}/")
    there = {str(path.relative_to(patches)) for path in patches.rglob("*.patch")}
    return wrong + [f"{name}: not in patches/series" for name in sorted(there - set(listed))]


def main():
    source = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "work" / "virtax"
    patches = ROOT / "patches"
    lines = [line.split("#")[0].strip() for line in (patches / "series").read_text().splitlines()]
    listed = [line for line in lines if line]
    wrong = problems(patches, listed, licences((source / "REUSE.toml").read_text()))
    print("\n".join(wrong) if wrong else f"{len(listed)} patches, each in its place and under the licence of what it changes")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
