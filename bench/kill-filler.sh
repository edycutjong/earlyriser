#!/bin/bash
# M9 and acceptance A11: the storage server killed while a machine waits for memory, a disk read and write in flight.
# A run counts when, at the kill, pages were still to come and a processor waited. Runs until --runs count.
#
# usage: bench/kill-filler.sh --name SERIES --machine NAME [--runs 20] [--limit-s 120]
#   --limit-s   how long all memory may take to be here after the server is back: twice the time a stock wake takes to
#               bring it all on this disk, read from the series of bench/first-answer.sh
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" machine="" runs=20 limit=120
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machine) machine=$2 ;;
    --runs) runs=$2 ;;
    --limit-s) limit=$2 ;;
    *) die "usage: see the head of bench/kill-filler.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machine" ] || die "--name and --machine are needed"
server_only
URL=""
out=$results/$series
mkdir -p "$out"
environment "$out"
printf 'run\tside\tcold\tcounted\tall_after_kill_s\twrong\tdisk\tnote\n' >"$out/runs.tsv"

one() { # try
    local cold=no counted=no after=- wrong=- disk=- text="" now_ t0 answer reader
    restore_state
    side ours
    drop_caches
    cold && cold=yes
    vx machine wake "$machine" --wait >/dev/null
    vx machine exec "$machine" -- sh -c 'nohup sh -c "while :; do dd if=/dev/urandom of=/root/io bs=64k count=256 conv=fsync; cat /root/disk-check >/dev/null; done" >/dev/null 2>&1 &'
    ask "$machine" /random/5 >"$out/$1-random.log" 2>&1 &
    reader=$!
    for _ in $(seq 100); do
        now_=$(arriving)
        jq -e '.waiting > 0 and .arrived < .declared' <<<"$now_" >/dev/null && break
        sleep 0.02
    done
    jq -e '.waiting > 0 and .arrived < .declared' <<<"$now_" >/dev/null && counted=yes
    note "killing the storage server: $now_"
    t0=$(now)
    sudo systemctl kill --signal=KILL virtax-storage.service
    for _ in $(seq $((limit * 10))); do
        all_arrived && { after=$(since "$t0"); break; }
        sleep 0.1
    done
    note "after the kill: $(arriving)"
    wait "$reader" || text="the reads in the machine failed"
    if answer=$(ask "$machine" /all); then
        wrong=$(awk '{ print $4 }' <<<"$answer")
        note "$answer"
    else
        text="${text:+$text; }the machine did not answer after the kill"
    fi
    if vx machine exec "$machine" -- sh -c 'sha256sum -c /root/disk-check.sha256' >/dev/null; then disk=same; else disk=DIFFERS; fi
    printf '%s\tours\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$cold" "$counted" "$after" "$wrong" "$disk" "$text" >>"$out/runs.tsv"
    vx machine stop "$machine" --force --wait >/dev/null
}

try=0
while [ "$(awk -F'\t' '$4 == "yes"' "$out/runs.tsv" | wc -l)" -lt "$runs" ]; do
    try=$((try + 1))
    [ "$try" -le $((runs * 3)) ] || die "only $(awk -F'\t' '$4 == "yes"' "$out/runs.tsv" | wc -l) of $try runs counted: the kill comes too late"
    note "try $try"
    one "$try" 2>&1 | tee "$out/$try.log"
done
note "$try tries, $runs counted, $((try - runs)) came too late"
python3 "$root/bench/table.py" "$out/runs.tsv" all_after_kill_s wrong | tee "$out/table.md"
