#!/bin/bash
# M8: how many reads of memory nobody waits for should be on their way while somebody waits. web at one size, five
# runs a setting. With 0, no such read starts until nobody has waited for a second; it is never picked.
#
# usage: bench/in-flight.sh --name SERIES --machine NAME [--url URL] [--settings "0 1 4 8 16 64 256"]
set -euo pipefail
here=$(dirname "$0")
series="" machine="" url=() settings="0 1 4 8 16 64 256"
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machine) machine=$2 ;;
    --url) url=(--url "$2") ;;
    --settings) settings=$2 ;;
    *) echo "usage: see the head of bench/in-flight.sh" >&2; exit 2 ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machine" ] || { echo "--name and --machine are needed" >&2; exit 2; }
for reads in $settings; do
    EARLY_READS=$reads "$here/first-answer.sh" --name "$series/reads-$reads" --machine "$machine" --workload web \
        --runs 5 --sides ours "${url[@]}"
done
