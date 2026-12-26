#!/bin/bash
# M11: what a neighbour pays while another machine wakes. The neighbour is a db machine that reads its disk; it runs
# pgbench's selects at 50 a second for one window; in the middle of it the other machine wakes (or nothing happens).
# The table gives the neighbour's median, 99th percentile and worst response time of each window.
#
# Both machines are prepared into one saved state: bench/prepare.sh twice, the neighbour with --workload db and more
# GiB than its memory holds. usage: bench/neighbour.sh --name SERIES --neighbour NAME --machine NAME [--runs 10]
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
out=$results/$series
mkdir -p "$out"
environment "$out"
echo "window $window s, neighbour $neighbour, shuffle seed $seed; sides: alone, stock, ours" >>"$out/environment.txt"
printf 'run\tside\tcold\trequests\tmedian_ms\tp99_ms\tworst_ms\tnote\n' >"$out/runs.tsv"

pg() { vx machine exec "$neighbour" -- sh -c "$1"; }

one() { # run side
    local bench
    restore_state
    side "$([ "$2" = alone ] && echo stock || echo "$2")"
    drop_caches
    vx machine wake "$neighbour" --wait >/dev/null
    pg "rm -f /tmp/n.*; su postgres -c 'pgbench -n -S -R 50 -T $((window + 60)) postgres' >/dev/null 2>&1; true"
    posix_drop_pool
    pg "rm -f /tmp/n.*; nohup su postgres -c 'pgbench -n -S -R 50 -T $window -l --log-prefix=/tmp/n postgres' >/tmp/bench.out 2>&1 &"
    sleep $((window / 3))
    if [ "$2" != alone ]; then
        vx machine wake "$machine" --wait >/dev/null
        note "$2: $machine woke"
    fi
    sleep $((window - window / 3 + 5))
    bench=$(pg 'cat /tmp/n.*' | awk '{ print $3 / 1000 }' | sort -g | python3 -c '
import sys
times = [float(line) for line in sys.stdin]
n = len(times)
print(n, times[n // 2], times[min(n - 1, int(n * 0.99))], times[-1], sep="\t") if n else print(0, "-", "-", "-", sep="\t")')
    printf '%s\t%s\tyes\t%s\t\n' "$1" "$2" "$bench" >>"$out/runs.tsv"
    [ "$2" = alone ] || vx machine hibernate "$machine" --wait >/dev/null
    vx machine hibernate "$neighbour" --wait >/dev/null
}

# Only the pool's blocks: dropping every cache would make the neighbour cold, and we would time its warm-up.
posix_drop_pool() {
    sudo python3 -c 'import os, sys
file = os.open(sys.argv[1], os.O_RDONLY)
os.posix_fadvise(file, 0, 0, os.POSIX_FADV_DONTNEED)' "$pool"
}

while read -r run who; do
    note "run $run $who"
    one "$run" "$who" 2>&1 | tee "$out/$run-$who.log"
done < <(shuffled "$runs" "$seed" alone stock ours)
python3 "$root/bench/table.py" "$out/runs.tsv" median_ms p99_ms worst_ms requests | tee "$out/table.md"
