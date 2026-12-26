#!/bin/bash
# Acceptance A17: the same first answer for a machine started from a point instead of woken. The point is captured
# once from the machine of the saved state; each run starts a new machine from it, stock or ours.
#
# usage: bench/from-a-point.sh --name SERIES --machine NAME [--runs 20] [--sides stock,ours] [--seed 1]
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" machine="" runs=20 sides=stock,ours seed=1
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machine) machine=$2 ;;
    --runs) runs=$2 ;;
    --sides) sides=$2 ;;
    --seed) seed=$2 ;;
    *) die "usage: see the head of bench/from-a-point.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machine" ] || die "--name and --machine are needed"
server_only
URL=""
read -r -a side_list <<<"${sides//,/ }"
out=$results/$series
mkdir -p "$out"
environment "$out"
printf 'run\tside\tcold\tearly\tfirst_s\tnote\n' >"$out/runs.tsv"

restore_state
side stock
vx machine wake "$machine" --wait >/dev/null
point=$(vx machine capture "$machine" --json | jq -r .id)
vx point wait "$point" >/dev/null
boot_disk=$(vx point get "$point" --json | jq -r '[.. | objects | .disk? // empty] | first')
disk=$(vx disk copy "$boot_disk" --json | jq -r .id)
asleep "$machine"
save_state
note "point $point, a copy of its boot disk $disk, saved with them"

one() { # run side
    local cold=no early=- t0 first=- text=""
    restore_state
    side "$2"
    drop_caches
    cold && cold=yes
    t0=$(now)
    if vx machine create "$disk" --name fork --point "$point" --wait >/dev/null && ask fork / >/dev/null; then
        first=$(since "$t0")
    else
        text="no answer"
    fi
    [ "$2" = stock ] || { early=no; arriving | jq -e '.arrived < .declared or .waits > 0' >/dev/null && early=yes; }
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$cold" "$early" "$first" "$text" >>"$out/runs.tsv"
    vx machine stop fork --force --wait >/dev/null
    vx machine remove fork >/dev/null
}

while read -r run who; do
    note "run $run $who"
    one "$run" "$who" 2>&1 | tee "$out/$run-$who.log"
done < <(shuffled "$runs" "$seed" "${side_list[@]}")
python3 "$root/bench/table.py" "$out/runs.tsv" first_s | tee "$out/table.md"
