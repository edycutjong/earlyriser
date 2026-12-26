#!/bin/bash
# M11: what a neighbour pays while another machine wakes. The neighbour is a db machine that reads its disk; it runs
# pgbench's selects at 50 a second for one window; in the middle of it the other machine wakes (or nothing happens).
# The table gives the neighbour's median, 99th percentile and worst response time of each window.
#
# Both machines are prepared into one saved state: bench/prepare.sh twice, the neighbour with --workload db and more
# data than its memory holds (--gib 1 --data-gib 4). Before each window it runs one-minute windows until three medians
# in a row have a mean latency within 10 %; a run where that does not happen in ten minutes fails. usage: bench/neighbour.sh --name SERIES --neighbour NAME --machine NAME [--runs 10]
#   [--window 180] [--seed 1]
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" neighbour="" machine="" runs=10 window=180 seed=1
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --neighbour) neighbour=$2 ;;
    --machine) machine=$2 ;;
    --runs) runs=$2 ;;
    --window) window=$2 ;;
    --seed) seed=$2 ;;
    *) die "usage: see the head of bench/neighbour.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$neighbour" ] && [ -n "$machine" ] || die "--name, --neighbour and --machine are needed"
server_only
URL=""
neighbour=$(id_of "$neighbour")
machine=$(id_of "$machine")
out=$results/$series
mkdir -p "$out"
environment "$out"
echo "window $window s, neighbour $neighbour, shuffle seed $seed; sides: alone, stock, ours" >>"$out/environment.txt"
printf 'run\tside\tcold\tearly\tpool_cached_mib\trequests\tmedian_ms\tp99_ms\tworst_ms\tnote\n' >"$out/runs.tsv"

pg() { vx machine exec "$neighbour" -- sh -c "$1"; }

# One-minute windows of the neighbour's own selects until three in a row have a mean latency within 10 %.
steady() {
    local seen="" last
    for _ in $(seq 10); do
        last=$(pg 'pgbench -U postgres -n -S -R 50 -T 60 postgres' | awk '/^latency average/ { print $4 }')
        [ -n "$last" ] || return 1
        seen="$seen $last"
        note "warming: $last ms"
        awk '{ if (NF < 3) exit 1; lo = hi = $NF; for (i = NF - 2; i <= NF; i++) { if ($i < lo) lo = $i; if ($i > hi) hi = $i }; exit !(hi <= lo * 1.1) }' <<<"$seen" &&
            return 0
    done
    return 1
}

one() { # run side
    local bench cached cold=no early=- started text=""
    restore_state
    side "$([ "$2" = alone ] && echo stock || echo "$2")"
    drop_caches
    vx machine wake "$neighbour" --wait >/dev/null
    steady || die "the neighbour's times did not become steady"
    posix_drop_pool
    # A pinned copy of a layer on the worker's disk is read before the pool: with one, the run is not cold.
    [ -n "$(sudo find "$virtax_state/storage/memory" -type f 2>/dev/null)" ] || cold=yes
    started=$(date +'%Y-%m-%d %H:%M:%S')
    cached=$(sudo fincore --noheadings --bytes --output RES "$pool" | awk '{ print int($1 / 1048576) }')
    pg "rm -f /tmp/n.*; nohup pgbench -U postgres -n -S -R 50 -T $window -l --log-prefix=/tmp/n postgres >/tmp/bench.out 2>&1 &"
    sleep $((window / 3))
    if [ "$2" != alone ]; then
        vx machine wake "$machine" --wait >/dev/null
        note "$2: $machine woke"
    fi
    sleep $((window - window / 3 + 5))
    bench=$(pg 'cat /tmp/n.*' | awk 'NF >= 6 && $3 + 0 > 0 { print $3 / 1000 }' | sort -g | python3 -c '
import sys
times = [float(line) for line in sys.stdin]
n = len(times)
if not n:
    sys.exit("no request was logged")
print(n, times[n // 2], times[min(n - 1, int(n * 0.99))], times[-1], sep="\t")')
    if [ "$2" != alone ]; then
        # One window for every side, long enough that all the memory is here in it: else the row is not counted.
        jq -e '.unfinished == 0 and .failed == 0' <<<"$(arriving "")" >/dev/null || text="not all memory came within the window"
    fi
    if [ "$2" = ours ]; then
        early=no
        jq -e '.declared > 0' <<<"$(arriving "$started")" >/dev/null && early=yes
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$cold" "$early" "$cached" "$bench" "$text" >>"$out/runs.tsv"
    [ "$2" = alone ] || vx machine hibernate "$machine" --wait >/dev/null
    asleep "$neighbour"
}

# Only the pool's blocks, so that the sleeping machine's memory comes from the disk. The neighbour's own disk blocks in
# the pool go with them; what it holds in its own memory stays. Dropping every cache would make it cold all over.
# (Written pages first: they are not dropped while dirty. The sleeping machine's memory is read by nobody else, so it
# stays out until the wake; pool_cached_mib says what the neighbour had back right after.)
posix_drop_pool() {
    sudo python3 -c 'import os, sys
file = os.open(sys.argv[1], os.O_RDONLY)
os.fdatasync(file)
os.posix_fadvise(file, 0, 0, os.POSIX_FADV_DONTNEED)' "$pool"
}

while read -r run who; do
    note "run $run $who"
    tried "$out/$run-$who.log" one "$run" "$who"
    [ "$ran" = 0 ] || printf '%s\t%s\t-\t-\t-\t-\t-\t-\t-\t%s\n' "$run" "$who" "the run failed: see $run-$who.log" >>"$out/runs.tsv"
done < <(shuffled "$runs" "$seed" alone stock ours)
finished "$out"
python3 "$root/bench/table.py" "$out/runs.tsv" median_ms p99_ms worst_ms requests pool_cached_mib | tee "$out/table.md"
