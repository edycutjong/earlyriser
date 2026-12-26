#!/usr/bin/env python3
"""A table from a series' runs.tsv: for each side and each number, how many runs, median, lowest, highest and every value.

A run that was not cold is not counted and is said so. A run of ours that did not start early is a failure, listed,
and not a data point. Nothing is averaged.

usage: table.py runs.tsv [column ...]     the columns to show; every column of numbers unless given
"""
import csv
import sys
from statistics import median

NOT_NUMBERS = {"run", "side", "cold", "early", "note"}


def number(text):
    try:
        return float(text)
    except ValueError:
        return None


def table(rows, wanted=()):
    """The markdown of a series: `rows` as dictionaries with the columns side, cold, early and the numbers."""
    if not rows:
        return "No run.\n"
    columns = list(wanted) or [name for name in rows[0] if name not in NOT_NUMBERS]
    sides = list(dict.fromkeys(row["side"] for row in rows))
    counted, out = {}, []
    for side in sides:
        of_side = [row for row in rows if row["side"] == side]
        warm = [row["run"] for row in of_side if row.get("cold", "yes") != "yes"]
        failed = [
            row["run"] for row in of_side if row.get("cold", "yes") == "yes" and side != "stock" and row.get("early") == "no"
        ]
        counted[side] = [row for row in of_side if row["run"] not in warm + failed]
        if warm:
            out.append(f"Not cold, not counted: {side} run {', '.join(warm)}.")
        if failed:
            out.append(f"**Did not start early, a failure:** {side} run {', '.join(failed)}.")
    head = ["", "side", "n", "median", "lowest", "highest", "every value"]
    lines = ["| " + " | ".join(head[1:]) + " |", "|" + "---|" * (len(head) - 1)]
    for column in columns:
        lines.append(f"| **{column}** |" + " |" * (len(head) - 2))
        for side in sides:
            values = [value for row in counted[side] if (value := number(row.get(column, ""))) is not None]
            if not values:
                lines.append(f"| {side} | 0 | not run | | | |")
                continue
            every = " ".join(f"{value:g}" for value in sorted(values))
            lines.append(f"| {side} | {len(values)} | {median(values):g} | {min(values):g} | {max(values):g} | {every} |")
    return "\n".join(out + ([""] if out else []) + lines) + "\n"


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    with open(sys.argv[1], newline="") as file:
        rows = list(csv.DictReader(file, delimiter="\t"))
    print(table(rows, sys.argv[2:]), end="")


if __name__ == "__main__":
    main()
