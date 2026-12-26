#!/bin/bash
# M1, M3, M4 (and M2 with --url): how long from a request to a sleeping machine until its first answer, stock and ours,
# every run from the same saved state and cold, in shuffled order. With ours it also counts how much of the memory was
# here at the first answer, how often a processor waited, and how long until everything was here. After that, a web or
# all machine reads every filled page: a wrong one takes the run out of the table and is said above it. --check-only N
# adds N wakes of ours that compare pages from the first moment and read every page once all is here (acceptance A10).
#
# usage: bench/first-answer.sh --name SERIES --machine NAME --workload web|db|all [--runs 20] [--sides stock,ours]
#                              [--url https://HOSTNAME] [--check-only 0] [--seed 1]
# With --url the request goes through the host that wakes the machine (web and all); without it the machine is woken
# with vx and asked with vx exec. A run that fails is written down and the series goes on. Logs: results/server/SERIES/.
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
[ -z "$URL" ] || [ "$workload" != db ] || die "a db machine is asked with vx exec, which does not wake it: not with --url"
[ "$check_only" = 0 ] || [ "$workload" != db ] || die "--check-only needs guest/check inside: web or all"
server_only
machine=$(id_of "$machine")
read -r -a side_list <<<"${sides//,/ }"

out=$results/$series
mkdir -p "$out"
environment "$out"
echo "machine $machine, workload $workload, sides $sides, shuffle seed $seed, early_reads ${EARLY_READS:-8}${URL:+, through $URL}" \
    >>"$out/environment.txt"
printf 'run\tside\tcold\tearly\tfirst_s\tall_here_s\there_at_first_pct\twaits\tlongest_ms\tpieces_waited\trefused\twrong\tnote\n' >"$out/runs.tsv"

first_answer() {
    case "$workload" in
    web) ask "$machine" / ;;
    all) ask "$machine" /all ;;
    db) vx machine exec "$machine" -- psql -U postgres -qtAc 'select abalance from pgbench_accounts where aid = 1' postgres ;;
    esac
}

# The request made again and again while the rest of the memory comes (M4).
small() {
    case "$workload" in
    db) first_answer ;;
    *) ask "$machine" / ;;
    esac
}

pieces_waited() { # since
    sudo journalctl -u virtax-storage.service --since "$1" -o cat | grep -c 'a piece somebody waited for is here' || true
}

ready() { # side: the saved state, the side's programs and module, a sleeping machine and empty caches
    restore_state
    side "$1"
    [ "$(phase "$machine")" = hibernated ] || die "$machine is not hibernated in the saved state"
    drop_caches
}

one() { # run side
    local run=$1 who=$2 cold=no early=- all=- pct=- waits=- longest=- pieces=- refused=- wrong=n/a text=""
    local started t0 woke=- first=- answer state until asked
    ready "$who"
    cold && cold=yes
    started=$(date +'%Y-%m-%d %H:%M:%S')
    t0=$(now)
    if [ -z "$URL" ]; then
        vx machine wake "$machine" --wait >/dev/null || text="wake failed"
        woke=$(since "$t0")
    fi
    if answer=$(first_answer 2>&1); then
        first=$(since "$t0")
    else
        text="${text:+$text; }no answer: $(echo "$answer" | tail -n 1 | tr '\t' ' ')"
    fi
    note "first answer after $first s: $answer"
    if [ "$who" = stock ]; then
        all=$woke # all of stock's memory is here before its machine runs
    else
        state=$(arriving "$started")
        note "at the first answer: $state"
        pct=$(jq -r 'if .declared > 0 then (100 * .arrived / .declared * 10 | floor / 10) else 100 end' <<<"$state")
        waits=$(jq -r .waits <<<"$state")
        longest=$(jq -r '.longest_ms * 10 | floor / 10' <<<"$state")
        pieces=$(pieces_waited "$started")
        early=no
        jq -e '.declared > 0' <<<"$state" >/dev/null && early=yes
        until=$((SECONDS + 600))
        while :; do
            state=$(arriving "$started")
            if ! jq -e '.failed == 0' <<<"$state" >/dev/null; then
                text="${text:+$text; }a layer was given up"
                break
            fi
            if jq -e '.unfinished == 0' <<<"$state" >/dev/null; then
                all=$(since "$t0")
                break
            fi
            if [ "$SECONDS" -ge "$until" ]; then
                text="${text:+$text; }not all here after 600 s"
                break
            fi
            note "arriving: $state"
            asked=$(now)
            small >/dev/null 2>&1 || true
            note "a small request while the rest arrives: $(since "$asked") s"
            sleep 0.1
        done
        state=$(arriving "$started")
        note "all here: $state"
        # A layer the module declared means the wake took the early way.
        jq -e '.declared > 0' <<<"$state" >/dev/null && early=yes
        refused=$(jq -r .turned_away <<<"$state")
    fi
    if [ "$workload" != db ]; then
        answer=$(ask "$machine" /all) || answer=""
        note "every page: $answer"
        wrong=$(wrong_of "$answer")
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$run" "$who" "$cold" "$early" "$first" "$all" "$pct" \
        "$waits" "$longest" "$pieces" "$refused" "$wrong" "$text" >>"$out/runs.tsv"
    asleep "$machine" || die "after run $run ($who) the machine does not sleep: $(held)"
}

check() { # run: acceptance A10, --check-only
    local run=$1 read=0 wrong=0 answer all="" text="" started refused
    ready ours
    started=$(date +'%Y-%m-%d %H:%M:%S')
    [ -n "$URL" ] || vx machine wake "$machine" --wait >/dev/null
    while :; do
        answer=$(ask "$machine" /random/1) || { text="a read failed"; break; }
        note "$answer"
        [[ $answer == "read "* ]] || { text="not the checker's answer: $answer"; break; }
        read=$((read + $(awk '{ print $2 }' <<<"$answer")))
        wrong=$((wrong + $(awk '{ print $4 }' <<<"$answer")))
        jq -e '.unfinished == 0 or .failed > 0' <<<"$(arriving "")" >/dev/null && break
    done
    all=$(ask "$machine" /all) || all=""
    note "$all"
    if [ "$(wrong_of "$all")" = failed ]; then
        text="${text:+$text; }reading all of it failed"
    else
        wrong=$((wrong + $(wrong_of "$all")))
    fi
    refused=$(arriving "$started" | jq -r .turned_away)
    printf '%s\t%s\t%s\t%s\t%s\n' "$run" "$read" "$wrong" "$refused" "$text" >>"$out/checked.tsv"
    asleep "$machine" || die "after check $run the machine does not sleep"
}

failed_row() { # run side
    printf '%s\t%s\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t%s\n' "$1" "$2" "the run failed: see $1-$2.log" >>"$out/runs.tsv"
}

while read -r run who; do
    note "run $run $who"
    tried "$out/$run-$who.log" one "$run" "$who"
    [ "$ran" = 0 ] || failed_row "$run" "$who"
done < <(shuffled "$runs" "$seed" "${side_list[@]}")

if [ "$check_only" -gt 0 ]; then
    printf 'run\tread_while_arriving\twrong\trefused_callers\tnote\n' >"$out/checked.tsv"
    for run in $(seq "$check_only"); do
        tried "$out/check-$run.log" check "$run"
        [ "$ran" = 0 ] || printf '%s\t0\t-\t-\tthe check failed\n' "$run" >>"$out/checked.tsv"
    done
    note "checked wakes: $(awk -F'\t' 'NR > 1 && $2 > 0 && $3 == 0 && $4 == 0 && $5 == ""' "$out/checked.tsv" | wc -l) of $check_only count and are clean"
fi
finished "$out"
python3 "$root/bench/table.py" "$out/runs.tsv" | tee "$out/table.md"
