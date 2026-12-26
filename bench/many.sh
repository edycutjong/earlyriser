#!/bin/bash
# M7: machines woken at the same moment, stock and ours. The machines are prepared one after another into one saved
# state (bench/prepare.sh for each). Each run wakes all the machines given at once; give 1, 2, 4 and 8 of them.
#
# usage: bench/many.sh --name SERIES --machines a,b,c [--runs 20] [--sides stock,ours] [--seed 1]
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" machines="" runs=20 sides=stock,ours seed=1
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machines) machines=$2 ;;
    --runs) runs=$2 ;;
    --sides) sides=$2 ;;
    --seed) seed=$2 ;;
    *) die "usage: see the head of bench/many.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machines" ] || die "--name and --machines are needed"
server_only
read -r -a side_list <<<"${sides//,/ }"
read -r -a names <<<"${machines//,/ }"
all=()
for name in "${names[@]}"; do all+=("$(id_of "$name")"); done
out=$results/$series
mkdir -p "$out"
environment "$out"
echo "shuffle seed $seed, machines $machines" >>"$out/environment.txt"
printf 'run\tside\tcold\tearly\tmachines\tslowest_first_s\tevery_first_s\tnote\n' >"$out/runs.tsv"

wake_one() { # machine start file
    if vx machine wake "$1" --wait >/dev/null && URL="" ask "$1" / >/dev/null; then
        since "$2" >"$3"
    else
        echo failed >"$3"
    fi
}

one() { # run side
    local cold=no early=- started t0 machine times=() text=""
    restore_state
    side "$2"
    drop_caches
    cold && cold=yes
    started=$(date +'%Y-%m-%d %H:%M:%S')
    t0=$(now)
    for machine in "${all[@]}"; do
        wake_one "$machine" "$t0" "$out/$1-$2-$machine.time" &
    done
    wait
    for machine in "${all[@]}"; do
        times+=("$(cat "$out/$1-$2-$machine.time")")
        rm "$out/$1-$2-$machine.time"
    done
    local slowest=-
    if [[ " ${times[*]} " == *" failed "* ]]; then
        text="a machine did not answer" # and no slowest: it would be the slowest of those that did
    else
        slowest=$(printf '%s\n' "${times[@]}" | sort -g | tail -n 1)
    fi
    all_here || text="${text:+$text; }not all memory came"
    if [ "$2" != stock ]; then
        # Fewer layers brought early than machines woken: one of them did not start early. (Not proof that each did.)
        early=no
        [ "$(brought_since "$started" | sort -u | wc -l)" -lt "${#all[@]}" ] || early=yes
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$cold" "$early" "${#all[@]}" "$slowest" "${times[*]}" "$text" >>"$out/runs.tsv"
    # All of them first: the module holds something as long as any of them runs.
    # (One that never woke can't be hibernated: asleep, below, says whether each does sleep.)
    for machine in "${all[@]}"; do vx machine hibernate "$machine" --wait >/dev/null || true; done
    for machine in "${all[@]}"; do asleep "$machine"; done
}

while read -r run who; do
    note "run $run $who"
    tried "$out/$run-$who.log" one "$run" "$who"
    [ "$ran" = 0 ] || printf '%s\t%s\t-\t-\t%s\t-\t-\t%s\n' "$run" "$who" "${#all[@]}" "the run failed: see $run-$who.log" >>"$out/runs.tsv"
done < <(shuffled "$runs" "$seed" "${side_list[@]}")
finished "$out"
python3 "$root/bench/table.py" "$out/runs.tsv" slowest_first_s | tee "$out/table.md"
