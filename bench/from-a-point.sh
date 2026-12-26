#!/bin/bash
# Acceptance A17: the same first answer for a machine started from a point instead of woken. The point is captured
# once from the machine of the saved state; each run starts a new machine from it, stock or ours, and reads every page
# of it after the first answer. NAME is a web or all machine.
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
machine=$(id_of "$machine")
out=$results/$series
mkdir -p "$out"
environment "$out"
printf 'run\tside\tcold\tearly\tfirst_s\twrong\tnote\n' >"$out/runs.tsv"

restore_state
side stock
vx machine wake "$machine" --wait >/dev/null
point=$(vx machine capture "$machine" --json | jq -er .id)
vx point wait "$point" >/dev/null
# A machine made from the point needs the devices of the one it was taken from.
net=$(vx machine get "$machine" --json | jq -er '[.shape.devices[] | select(.kind == "net")][0].network')
boot_disk=$(vx point get "$point" --json | jq -er '.disks[0].disk')
disk=$(vx disk copy "$boot_disk" --json | jq -er .id)
vx disk wait "$disk" >/dev/null
asleep "$machine"
# Its own saved state: the one bench/prepare.sh made stays as it is, for the other scripts.
saved_state=/var/lib/virtax.saved-point
save_state
# Where the machine's memory lies in the pool goes with it, for the disk's speed.
sudo cp /var/lib/virtax.saved.memory-mib "$saved_state.memory-mib"
note "point $point, a copy of its boot disk $disk, saved with them"

one() { # run side
    local cold=no early=- t0 first=- wrong=- text="" fork="" started answer
    restore_state
    side "$2"
    drop_caches
    cold && cold=yes
    started=$(date +'%Y-%m-%d %H:%M:%S')
    t0=$(now)
    if fork=$(vx machine create "$disk" --name fork --net "eth0=$net" --point "$point" --wait --json | jq -er .id) && ask "$fork" / >/dev/null; then
        first=$(since "$t0")
    else
        text="no answer"
    fi
    if [ "$2" != stock ]; then
        all_here || text="${text:+$text; }not all memory came"
        early=no
        jq -e '.declared > 0' <<<"$(arriving "$started")" >/dev/null && early=yes
    fi
    if [ -z "$text" ]; then
        answer=$(ask "$fork" /all) || answer=""
        note "every page: $answer"
        wrong=$(wrong_of "$answer")
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$cold" "$early" "$first" "$wrong" "$text" >>"$out/runs.tsv"
    vx machine stop "$fork" --force --wait >/dev/null
    vx machine remove "$fork" >/dev/null
}

while read -r run who; do
    note "run $run $who"
    tried "$out/$run-$who.log" one "$run" "$who"
    [ "$ran" = 0 ] || printf '%s\t%s\t-\t-\t-\t-\t%s\n' "$run" "$who" "the run failed: see $run-$who.log" >>"$out/runs.tsv"
done < <(shuffled "$runs" "$seed" "${side_list[@]}")
finished "$out"
python3 "$root/bench/table.py" "$out/runs.tsv" first_s | tee "$out/table.md"
