#!/bin/bash
# Acceptance A13: what virtax's operations do while a machine's memory is still arriving, one row each. To have time
# for it, early_reads is 1: one background read at a time while somebody waits or did in the last second, more after. A row counts only if pages were still to come when the operation
# started. Moving to another worker, unplugging and resizing are not run here: they need more than this one node.
#
# usage: bench/while-arriving.sh --name SERIES --machine NAME [--rows "exec pause capture hibernate fork delete"]
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" machine="" rows="exec pause capture hibernate fork delete"
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machine) machine=$2 ;;
    --rows) rows=$2 ;;
    *) die "usage: see the head of bench/while-arriving.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machine" ] || die "--name and --machine are needed"
server_only
machine=$(id_of "$machine")
URL=""
export EARLY_READS=1
out=$results/$series
mkdir -p "$out"
environment "$out"
printf 'row\tarriving_at_start\toperation\ttook_s\tafterwards\n' >"$out/rows.tsv"

whole_memory() { # machine: every page right once it is all here
    local wrong
    wrong=$(wrong_of "$(ask "$1" /all)")
    case "$wrong" in
    0) echo "every page right" ;;
    failed) echo "the memory could not be read" ;;
    *) echo "$wrong WRONG pages" ;;
    esac
}

one() { # row
    local row=$1 state=no t0 took=- said=ok after=- point disk net fork=""
    restore_state
    side ours
    drop_caches
    vx machine wake "$machine" --wait >/dev/null
    jq -e '.unfinished > 0' <<<"$(arriving "")" >/dev/null && state=yes
    t0=$(now)
    case "$row" in
    exec)
        vx machine exec "$machine" -- echo answers || said=failed
        took=$(since "$t0")
        after=$(whole_memory "$machine") || after=failed
        ;;
    pause)
        { vx machine pause "$machine" --wait >/dev/null && vx machine resume "$machine" --wait >/dev/null; } || said=failed
        took=$(since "$t0")
        after=$(whole_memory "$machine") || after=failed
        ;;
    capture)
        vx machine capture "$machine" --json >"$out/point.json" || said=failed
        took=$(since "$t0")
        after=$(whole_memory "$machine") || after=failed
        ;;
    hibernate)
        vx machine hibernate "$machine" --wait >/dev/null || said=failed
        took=$(since "$t0")
        vx machine wake "$machine" --wait >/dev/null && after=$(whole_memory "$machine") || after=failed
        ;;
    fork)
        net=$(vx machine get "$machine" --json | jq -er '[.shape.devices[] | select(.kind == "net")][0].network')
        point=$(vx machine capture "$machine" --json | jq -er .id)
        vx point wait "$point" >/dev/null
        disk=$(vx point get "$point" --json | jq -er '.disks[0].disk')
        { disk=$(vx disk copy "$disk" --json | jq -er .id) && vx disk wait "$disk" >/dev/null &&
            fork=$(vx machine create "$disk" --name "fork-$RANDOM" --net "eth0=$net" --point "$point" --wait --json | jq -er .id); } || said=failed
        took=$(since "$t0")
        after="the fork: $(whole_memory "$fork"); the first: $(whole_memory "$machine")" || after=failed
        if [ -n "$fork" ]; then
            vx machine stop "$fork" --force --wait >/dev/null
            vx machine remove "$fork" >/dev/null
        fi
        ;;
    delete)
        vx machine stop "$machine" --force --wait >/dev/null && vx machine remove "$machine" >/dev/null || said=failed
        took=$(since "$t0")
        sleep 12
        after=$(held | jq -r '"held 12 s later: \(.regions) regions, \(.layers) layers"')
        ;;
    *) die "no such row: $row" ;;
    esac
    [ "$state" = yes ] || said="$said, not counted: all memory was here when it started"
    printf '%s\t%s\t%s\t%s\t%s\n' "$row" "$state" "$said" "$took" "$after" >>"$out/rows.tsv"
    [ "$row" = delete ] || vx machine stop "$machine" --force --wait >/dev/null
}

for row in $rows; do
    note "row $row"
    tried "$out/$row.log" one "$row"
    [ "$ran" = 0 ] || printf '%s\t-\tfailed: see %s.log\t-\t-\n' "$row" "$row" >>"$out/rows.tsv"
done
finished "$out"
column -t -s $'\t' "$out/rows.tsv"
