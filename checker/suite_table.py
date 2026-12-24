#!/usr/bin/env python3
"""Reads the log of virtax's module suite and says what each test did.

The suite runs with --nocapture, so a test's own lines stand between its name
and its result. A name without a result is a test the run did not finish: it is
reported as "unfinished", never dropped. Some tests start the program again as
another process; what that one prints about itself is skipped.

usage: checker/suite_table.py LOG                 a table: test, result, first line of a panic
       checker/suite_table.py LOG --against TABLE  only what differs from that table; exits 1 if a test that
                                                   passed there does not pass here, or is missing
"""
import re
import sys
from pathlib import Path

START = re.compile(r"^test (\S+) \.\.\. (.*)$")
RESULT = re.compile(r"(?:^|\s)(ok|FAILED|ignored)$")
PANIC = re.compile(r"^thread .* panicked at (.*?):?$")


def read(log):
    """{test: (result, why)}, in the order they ran, and the count the suite announced."""
    tests, announced, current, why, take_next, child = {}, None, None, "", False, False
    for line in log.splitlines():
        if child:
            child = not line.startswith("test result:")
            continue
        if match := re.match(r"^running (\d+) tests?$", line):
            if announced is None:
                announced = int(match.group(1))
            else:
                child = True
            continue
        if line in ("failures:", "successes:") or line.startswith("test result:"):
            current = None
        elif match := START.match(line):
            current, why, take_next = match.group(1), "", False
            tests[current] = ("unfinished", "")
            line = match.group(2)
        if current is None:
            continue
        if take_next and line.strip():
            why, take_next = f"{why}: {line.strip()}", False
        elif not why and (match := PANIC.match(line)):
            why, take_next = match.group(1), True
        if match := RESULT.search(line):
            tests[current] = (match.group(1), why)
            current = None
    return tests, announced


def table(text):
    """{test: result} of a table this program wrote."""
    rows = [line.split("\t") for line in text.splitlines() if line and not line.startswith("#")]
    return {row[0]: row[1] for row in rows}


def main():
    words = sys.argv[1:]
    if len(words) not in (1, 3) or (len(words) == 3 and words[1] != "--against"):
        sys.exit(__doc__)
    tests, announced = read(Path(words[0]).read_text(errors="replace"))
    counts = {}
    for result, _ in tests.values():
        counts[result] = counts.get(result, 0) + 1
    summary = ", ".join(f"{count} {result}" for result, count in sorted(counts.items()))
    if len(words) == 1:
        print(f"# {len(tests)} of {announced} tests: {summary}")
        for name, (result, why) in tests.items():
            print("\t".join([name, result, why]).rstrip())
        return 0
    before = table(Path(words[2]).read_text())
    worse = 0
    for name, was in before.items():
        now = tests.get(name, ("missing", ""))
        if now[0] != was:
            worse += was == "ok"
            print(f"{name}\twas {was}\tis {now[0]}\t{now[1]}".rstrip())
    print(f"# {len(tests)} of {announced} tests: {summary}; {worse} that passed before do not now")
    return 1 if worse else 0


if __name__ == "__main__":
    sys.exit(main())
