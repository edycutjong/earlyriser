#!/bin/bash
# M10 and acceptance A18: pages that were only read while late should stay shared, not become the machine's own copy.
# x86-64 only (asynchronous faults). Each run wakes the machine, reads all of its memory, waits until all is here, and
# records what the module holds and how often KVM faulted asynchronously. A series with fewer than 100 such faults
# a run of ours shows nothing and says so.
#
# usage: bench/async-faults.sh --name SERIES --machine NAME [--runs 20] [--seed 1]
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" machine="" runs=20 seed=1
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machine) machine=$2 ;;
    --runs) runs=$2 ;;
    --seed) seed=$2 ;;
    *) die "usage: see the head of bench/async-faults.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machine" ] || die "--name and --machine are needed"
[ "$(uname -m)" = x86_64 ] || die "asynchronous faults are x86's"
server_only
URL=""
machine=$(id_of "$machine")
copies() { cat /sys/module/virtax_host/parameters/late_copies 2>/dev/null || echo 0; }
trace=/sys/kernel/tracing
event=$trace/events/kvm/kvm_async_pf_not_present/enable
out=$results/$series
mkdir -p "$out"
environment "$out"
printf 'run\tside\tcold\tearly\theld_mib\tasync_faults\tlate_copies\twrong\tnote\n' >"$out/runs.tsv"

one() { # run side
    local cold=no early=- faults mib before started answer text=""
    restore_state
    side "$2"
    drop_caches
    cold && cold=yes
    echo 65536 | sudo tee "$trace/buffer_size_kb" >/dev/null # or a large run overwrites its own first faults
    echo 1 | sudo tee "$event" >/dev/null
    echo | sudo tee "$trace/trace" >/dev/null
    before=$(copies)
    started=$(date +'%Y-%m-%d %H:%M:%S')
    vx machine wake "$machine" --wait >/dev/null
    answer=$(ask "$machine" /all) || answer=""
    all_here || text="not all memory came"
    if [ "$2" != stock ]; then
        early=no
        jq -e '.declared > 0' <<<"$(arriving "$started")" >/dev/null && early=yes
    fi
    faults=$(sudo grep -c 'kvm_async_pf_not_present' "$trace/trace" || true)
    echo 0 | sudo tee "$event" >/dev/null
    mib=$(held | jq -r '.in_memory / 1048576 | floor')
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$cold" "$early" "$mib" "$faults" \
        "$(($(copies) - before))" "$(wrong_of "$answer")" "$text" >>"$out/runs.tsv"
    asleep "$machine"
}

while read -r run who; do
    note "run $run $who"
    tried "$out/$run-$who.log" one "$run" "$who"
    [ "$ran" = 0 ] || printf '%s\t%s\t-\t-\t-\t-\t-\t-\t%s\n' "$run" "$who" "the run failed: see $run-$who.log" >>"$out/runs.tsv"
done < <(shuffled "$runs" "$seed" stock ours)
finished "$out"
python3 "$root/bench/table.py" "$out/runs.tsv" held_mib async_faults late_copies | tee "$out/table.md"
awk -F'\t' '$2 == "ours" && $6 < 100 { few++ } END { if (few) print few " runs of ours had fewer than 100 asynchronous faults: they do not count" }' \
    "$out/runs.tsv" | tee -a "$out/table.md"
