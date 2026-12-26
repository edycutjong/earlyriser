#!/bin/bash
# One wake of ours and one of virtax's, with every page's arrival written down (bench/watch-pages.py). To look at, not to
# measure: asking the module costs time inside it. So these are wakes of their own, and no series counts them.
#
# usage: bench/watch-wake.sh --name SERIES --machine NAME [--pages N]
# Writes SIDE.jsonl (the pages) and SIDE-marks.jsonl (when the wake was asked for, and when the machine answered), on one clock.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" machine="" pages=()
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machine) machine=$2 ;;
    --pages) pages=(--pages "$2") ;;
    *) die "usage: see the head of bench/watch-wake.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machine" ] || die "--name and --machine are needed"
server_only
URL=""
machine=$(id_of "$machine")
out=$results/$series
mkdir -p "$out"

for who in ours stock; do # ours first: it shows the names of the layers, which virtax's module can't list
    restore_state
    side "$who"
    drop_caches
    # Only around the wake: the watch opens the module's device, and a side can't be changed while it is open.
    sudo python3 "$root/bench/watch-pages.py" --bench "$root/bench" --out "$out/$who.jsonl" --layers "$out/layers.json" "${pages[@]}" &
    watch=$!
    sleep 0.5
    mark() { printf '{"clock":%s,"mark":"%s"}\n' "$(now)" "$1" >>"$out/$who-marks.jsonl"; }
    mark asked
    vx machine wake "$machine" --wait >/dev/null
    mark runs
    ask "$machine" / >/dev/null
    mark answered
    all_here >/dev/null || die "not all memory came"
    mark "all here"
    sleep 1
    # Only python itself: a pattern without the start would also match the sudo above, and the one that runs pkill.
    sudo pkill -TERM -f '^python3 .*/watch-pages\.py' || die "the watch had ended by itself"
    wait "$watch" || die "the watch failed"
    grep -q '"add"' "$out/$who.jsonl" || die "the watch saw no page of $who arrive"
    note "watched $who: $(grep -c '"add"' "$out/$who.jsonl") looks with new pages"
    answer=$(ask "$machine" /all)
    note "every page: $answer"
    [ "$(wrong_of "$answer")" = 0 ] || die "a wrong page"
    vx machine stop "$machine" --force --wait >/dev/null
done
sudo chown "$(id -u)" "$out"/*
