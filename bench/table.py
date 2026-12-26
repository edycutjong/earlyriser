#!/usr/bin/env python3
"""A table from a series' runs.tsv: for each side and each number, how many runs, median, lowest, highest and every value.

What is not counted is said above the table, run by run: a run that was not cold; a run with a note (something failed);
a run whose memory had a wrong page, or was not read (column wrong: 0, or n/a where there is nothing to read); a run of
ours that did not start early, which is a failure (the sides ours and record only); a try the script itself did not
count (column counted). Nothing is averaged.

usage: table.py runs.tsv [column ...]     the columns to show; every column of numbers unless given
"""
import csv
import sys
from statistics import median

NOT_NUMBERS = {"run", "side", "cold", "early", "note", "counted", "wrong"}
EARLY_SIDES = ("ours", "record")


def number(text):
    try:
        return float(text)
    except (TypeError, ValueError):
        return None


def why_not(row):
    """Why a run is not counted, as (heading, words to add to its number), or None when it is."""
    if row.get("note"):
        return "**Failed, not counted**", f" ({row['note']})"
    if row.get("cold", "yes") != "yes":
        return "Not cold, not counted", ""
    if row.get("wrong", "0") not in ("0", "n/a"):
        return "**Wrong or unread memory, not counted**", f" ({row['wrong']})"
    if row["side"] in EARLY_SIDES and row.get("early") == "no":
        return "**Did not start early, a failure**", ""
    if row.get("counted") == "no":
        return "The script did not count the try", ""
    return None


def table(rows, wanted=()):
    """The markdown of a series: `rows` as dictionaries with the columns side, cold, early and the numbers."""
    if not rows:
        return "No run.\n"
    columns = list(wanted) or [name for name in rows[0] if name not in NOT_NUMBERS]
    sides = list(dict.fromkeys(row["side"] for row in rows))
    counted, left_out = {side: [] for side in sides}, {}
    for row in rows:
        reason = why_not(row)
        if reason is None:
            counted[row["side"]].append(row)
        else:
            left_out.setdefault((reason[0], row["side"]), []).append(row["run"] + reason[1])
    out = [f"{heading}: {side} run {', '.join(runs)}." for (heading, side), runs in left_out.items()]
    head = ["side", "n", "median", "lowest", "highest", "every value"]
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for column in columns:
        lines.append(f"| **{column}** |" + " |" * (len(head) - 1))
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
