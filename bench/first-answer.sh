#!/bin/bash
# M1, M3, M4 (and M2 with --url): how long from a request to a sleeping machine until its first answer, stock and ours,
# every run from the same saved state and cold, in shuffled order. With ours it also counts how much of the memory was
# here at the first answer, how often a processor waited, and how long until everything was here. --check-only N adds
# N wakes of ours that compare pages from the first moment and read every page once all is here (acceptance A10).
#
# usage: bench/first-answer.sh --name SERIES --machine NAME --workload web|db|all [--runs 20] [--sides stock,ours]
#                              [--url https://HOSTNAME] [--check-only 0] [--seed 1]
# A run fails loudly in the table, not in the script: the series goes on. Logs: results/server/SERIES/.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" machine="" workload="" runs=20 sides=stock,ours check_only=0 seed=1
URL=""
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machine) machine=$2 ;;
    --workload) workload=$2 ;;
    --runs) runs=$2 ;;
    --sides) sides=$2 ;;
    --url) URL=$2 ;;
    --check-only) check_only=$2 ;;
    --seed) seed=$2 ;;
    *) die "usage: see the head of bench/first-answer.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machine" ] && [[ $workload =~ ^(web|db|all)$ ]] || die "--name, --machine and --workload are needed"
server_only
read -r -a side_list <<<"${sides//,/ }"

out=$results/$series
mkdir -p "$out"
environment "$out"
echo "shuffle seed $seed, sides $sides, $runs runs a side, workload $workload, url ${URL:-none (vx wake and exec)}" \
    >>"$out/environment.txt"
printf 'run\tside\tcold\tearly\tfirst_s\tall_here_s\there_at_first_pct\twaits\tpieces_waited\tnote\n' >"$out/runs.tsv"

first_answer() {
    case "$workload" in
    web) ask "$machine" / ;;
    all) ask "$machine" /all ;;
    db) vx machine exec "$machine" -- psql -U postgres -qtAc 'select abalance from pgbench_accounts where aid = 1' postgres ;;
    esac
}

ready() { # side: the saved state, the side's programs and module, a sleeping machine and empty caches
    restore_state
    side "$1"
    [ "$(phase "$machine")" = hibernated ] || die "$machine is not hibernated in the saved state"
    drop_caches
}

one() { # run side
    local run=$1 who=$2 cold=no early=- all=- pct=- waits=- pieces=- text="" started t0 first now_
    ready "$who"
    cold && cold=yes
    started=$(date +'%Y-%m-%d %H:%M:%S')
    t0=$(now)
    [ -n "$URL" ] || vx machine wake "$machine" --wait >/dev/null || text="wake failed"
    if answer=$(first_answer 2>&1); then
        first=$(since "$t0")
    else
        first=- text="${text:+$text; }no answer: $(echo "$answer" | tail -n 1 | tr '\t' ' ')"
    fi
    note "first answer after $first s: $answer"
    if [ "$who" != stock ]; then
        now_=$(arriving)
        note "at the first answer: $now_"
        pct=$(jq -r 'if .declared > 0 then (100 * .arrived / .declared * 10 | floor / 10) else 100 end' <<<"$now_")
        waits=$(jq -r .waits <<<"$now_")
        early=no
        if jq -e '.declared > .arrived or .waits > 0' <<<"$now_" >/dev/null; then early=yes; fi
        # M4: a small request every 100 ms until all is here, and how long each took.
        for _ in $(seq 6000); do
            all_arrived && break
            local asked
            asked=$(now)
            ask "$machine" / >/dev/null 2>&1 || true
            note "a small request while the rest arrives: $(since "$asked") s"
            sleep 0.1
        done
        all_arrived && all=$(since "$t0")
        now_=$(arriving)
        note "all here: $now_"
        waits=$(jq -r .waits <<<"$now_")
        pieces=$(sudo journalctl -u virtax-storage.service --since "$started" -o cat | grep -c 'a piece somebody waited for is here' || true)
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$run" "$who" "$cold" "$early" "$first" "$all" "$pct" "$waits" "$pieces" "$text" >>"$out/runs.tsv"
    asleep "$machine" || die "after run $run ($who) the machine does not sleep: $(held)"
}

check() { # run: acceptance A10, --check-only
    local run=$1 read=0 wrong=0 answer all="" text=""
    ready ours
    [ -n "$URL" ] || vx machine wake "$machine" --wait >/dev/null
    while ! all_arrived || [ "$read" = 0 ]; do
        answer=$(ask "$machine" /random/1) || { text="a read failed"; break; }
        note "$answer"
        all_arrived && break
        read=$((read + $(awk '{ print $2 }' <<<"$answer")))
        wrong=$((wrong + $(awk '{ print $4 }' <<<"$answer")))
    done
    all=$(ask "$machine" /all) || text="${text:+$text; }reading all of it failed"
    note "$all"
    wrong=$((wrong + $(awk '{ print $4 + 0 }' <<<"$all")))
    printf '%s\t%s\t%s\t%s\t%s\n' "$run" "$read" "$wrong" "$(arriving | jq -r .turned_away)" "$text" >>"$out/checked.tsv"
    asleep "$machine" || die "after check $run the machine does not sleep"
}

while read -r run who; do
    note "run $run $who"
    one "$run" "$who" 2>&1 | tee "$out/$run-$who.log"
done < <(shuffled "$runs" "$seed" "${side_list[@]}")

if [ "$check_only" -gt 0 ]; then
    [ "$workload" != db ] || die "--check-only needs guest/check inside: web or all"
    printf 'run\tread_while_arriving\twrong\trefused_callers\tnote\n' >"$out/checked.tsv"
    for run in $(seq "$check_only"); do
        check "$run" 2>&1 | tee "$out/check-$run.log"
    done
    note "checked wakes: $(awk -F'\t' 'NR > 1 && $2 > 0 && $3 == 0 && $4 == 0 && $5 == ""' "$out/checked.tsv" | wc -l) of $check_only count and are clean"
fi
disk_speed >>"$out/environment.txt"
python3 "$root/bench/table.py" "$out/runs.tsv" | tee "$out/table.md"
