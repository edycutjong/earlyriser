#!/usr/bin/env python3
"""Reads the log of virtax's module suite and says what each test did.

The suite runs with --nocapture, so a test's own lines stand between its name
and its result, and one of them may well end in "ok". So a result counts only
when it is the last one before the next test or the end of the list, and only
when the suite's own summary agrees. A name without a result is a test the run
did not finish: "unfinished", never dropped. Some tests start the program again
as another process; what that one prints about itself is skipped.

Three tests of the suite pass without testing anything when they are run this
way; they are "idle" here, never "ok".

usage: checker/suite_table.py LOG
           a table: test, result, first line of a panic
       checker/suite_table.py LOG --check [--against TABLE] [FILTER...]
           what is wrong with the run; exits 1 if anything is. With a table, a test that failed there may
           fail here too; anything else may not. With filters, only the table's tests that have one in their name
           are expected.
"""
import re
import sys
from pathlib import Path

START = re.compile(r"^test (\S+) \.\.\. (.*)$")
RESULT = re.compile(r"(?:^|\s)(ok|FAILED|ignored)$")
PANIC = re.compile(r"^thread .* panicked at (.*?):?$")
SUMMARY = re.compile(r"^test result: \S+ (\d+) passed; (\d+) failed; (\d+) ignored;")
GOOD = ("ok", "idle")

IDLE = {
    "away::handed_memory_is_filled_until_killed": "the other process of another test",
    "handing::handed_memory_is_written": "the other process of another test",
    "reading::a_running_machines_memory_is_read_through_the_module_and_through_a_mapping": "wants a running machine",
}


class Run:
    """What a log says: tests {name: (result, why)} in order, the count announced, the suite's own summary."""

    def __init__(self, log):
        self.tests, self.announced, self.summary = {}, None, None
        self.current, self.result = None, None
        why, take_next, child = "", False, False
        for line in log.splitlines():
            if child:
                child = not line.startswith("test result:")
                continue
            if match := re.match(r"^running (\d+) tests?$", line):
                if self.announced is None:
                    self.announced = int(match.group(1))
                else:
                    child = True
                continue
            if match := SUMMARY.match(line):
                self.settle(why)
                self.summary = tuple(int(count) for count in match.groups())
                break
            if line in ("failures:", "successes:"):
                self.settle(why)
            elif match := START.match(line):
                self.settle(why)
                self.current, why, take_next = match.group(1), "", False
                self.tests[self.current] = ("unfinished", "")
                line = match.group(2)
            if self.current is None:
                continue
            if take_next and line.strip():
                why, take_next = f"{why}: {line.strip()}", False
            elif not why and (match := PANIC.match(line)):
                why, take_next = match.group(1), True
            if match := RESULT.search(line):
                self.result = match.group(1)
        if self.current:  # the log ends inside this test: what looked like its result may be its own words
            self.tests[self.current] = ("unfinished", why)

    def settle(self, why):
        if self.current and self.result:
            idle = self.result == "ok" and IDLE.get(self.current)
            self.tests[self.current] = ("idle", idle) if idle else (self.result, why)
        self.current, self.result = None, None

    def count(self, *results):
        return sum(result in results for result, _ in self.tests.values())

    def headline(self):
        kinds = sorted({result for result, _ in self.tests.values()})
        return f"# {len(self.tests)} of {self.announced} tests: " + ", ".join(f"{self.count(kind)} {kind}" for kind in kinds)

    def incomplete(self):
        """Why this log is not a whole run that did something, one line each."""
        if not self.announced:
            return ["the suite ran no test"]
        wrong = []
        if len(self.tests) != self.announced:
            wrong.append(f"{self.announced} tests were announced and {len(self.tests)} began")
        if self.summary is None:
            wrong.append("the suite did not come to its end")
        elif self.summary != (self.count(*GOOD), self.count("FAILED"), self.count("ignored")):
            wrong.append(f"the suite counts {self.summary} passed, failed and ignored, and this table does not")
        return wrong


def table(text):
    """{test: result} of a table this program wrote."""
    rows = [line.split("\t") for line in text.splitlines() if line and not line.startswith("#")]
    return {row[0]: row[1] for row in rows}


def problems(run, before=None, filters=()):
    """What is wrong with a run, one line each; before is the table of an earlier one."""
    before = {name: was for name, was in (before or {}).items() if not filters or any(part in name for part in filters)}
    wrong = run.incomplete()
    wrong += [f"no test has {part} in its name" for part in filters if not any(part in name for name in run.tests)]
    for name, (result, why) in run.tests.items():
        was = before.get(name)
        if result not in GOOD and (result, was) != ("FAILED", "FAILED"):
            wrong.append(f"{name}: {result}{f', was {was}' if was else ''} {why}".rstrip())
    wrong += [f"{name}: missing, was {was}" for name, was in before.items() if name not in run.tests]
    return wrong


def main():
    words = sys.argv[1:]
    if not words or (len(words) > 1 and words[1] != "--check"):
        sys.exit(__doc__)
    run = Run(Path(words[0]).read_text(errors="replace"))
    if len(words) == 1:
        print(run.headline())
        for name, (result, why) in run.tests.items():
            print("\t".join([name, result, why]).rstrip())
        return 0
    before, filters = None, words[2:]
    if filters[:1] == ["--against"]:
        before, filters = table(Path(filters[1]).read_text()), filters[2:]
    wrong = problems(run, before, filters)
    print("\n".join(wrong) if wrong else "nothing wrong with the run" + (", held against the table" if before else ""))
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
