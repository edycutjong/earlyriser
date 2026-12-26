#!/bin/bash
# Does it run on virtax? One real machine, put to sleep and woken: by virtax, by ours with the setting off, by ours with it on, and by
# ours with the record of what the machine used at an earlier wake.
# Every page is read and compared. Then the machine is stopped by force: on virtax, on ours while memory is still
# coming, and on ours when all of it is here. And the storage server is killed while the machine waits for memory. Fails on a wrong page, on a wake of ours that did not start early, and on
# anything in the kernel's log that a module must not cause.
#
# This is about behaviour. The times it writes down are no measurement on a machine shared with others.
#
# usage: EARLYRISER_BENCH_SERVER=yes bench/live.sh [--runs 3] [--gib 2]
#   Needs a virtax server with no machines (tools/one-server.sh) and the built set (install/build.sh). Logs: results/server/live/.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

runs=3 gib=2
while [ $# -gt 0 ]; do
    case "$1" in
    --runs) runs=$2 ;;
    --gib) gib=$2 ;;
    *) die "usage: see the head of bench/live.sh" ;;
    esac
    shift 2
done
server_only
[ ! -e "$results/live" ] || die "$results/live is there already: move it aside"
out=$results/live
mkdir -p "$out"

# Into a file, and on the screen: if the kernel dies, what it said last is in the output of this script.
# shellcheck disable=SC2024 # the file is ours, on purpose
sudo dmesg --follow --time-format iso > >(tee "$out/kernel.log" | sed -u 's/^/kernel: /') 2>/dev/null &
trap 'sudo pkill -x dmesg || true' EXIT

"$root/bench/prepare.sh" --machine live --workload web --gib "$gib" --record
"$root/bench/first-answer.sh" --name live/wakes --machine live --workload web --runs "$runs" --sides stock,off,ours,record --check-only 3
machine=$(id_of live)

forced() { # side, early|late: the machine is woken, and stopped by force before or after all its memory is here
    local try
    note "a forced stop: $1, $2"
    restore_state
    side "$1"
    drop_caches
    vx machine wake "$machine" --wait >/dev/null
    ask "$machine" / >/dev/null
    [ "$2" = early ] || all_here || die "not all memory came"
    note "before it: $(arriving "")"
    vx machine stop "$machine" --force --wait >/dev/null
    for try in $(seq 120); do
        holds_nothing && break
        [ "$try" -lt 120 ] || die "the module still holds something $try seconds after a forced stop: $(held)"
        sleep 1
    done
    sleep 20 # the server that went silent did so within seconds
    note "after it: $(phase "$machine"), the module holds nothing, up $(cut -d' ' -f1 /proc/uptime) s"
    printf '%s\t%s\tok\n' "$1" "$2" >>"$out/forced-stops.tsv"
}
forced stock late
for _ in 1 2 3; do forced ours early; done
forced ours late

"$root/bench/kill-filler.sh" --name live/killed --machine live --runs 2

# What virtax itself does and says when its storage server is killed under a machine: to compare with ours.
note "the storage server killed under virtax's own wake"
restore_state
side stock
drop_caches
since=$(date +'%Y-%m-%d %H:%M:%S')
vx machine wake "$machine" --wait >/dev/null
sudo systemctl kill --signal=KILL virtax-storage.service
sleep 20
answer=$(ask "$machine" /all) || answer="no answer"
said=$(sudo journalctl -u virtax-worker.service --since "$since" -o cat | grep -c 'cannot be had back' || true)
note "virtax's own after the kill: $answer; its worker said of a block that it cannot be had back: $said times"
printf 'stock\t%s\t%s\n' "$(wrong_of "$answer")" "$said" >"$out/killed-stock.tsv"
vx machine stop "$machine" --force --wait >/dev/null

"$root/bench/watch-wake.sh" --name live/watched --machine live --pages $(((gib + 1) * 262144))

bad=0
wrong() { say "$*"; bad=1; }
awk -F'\t' -v runs="$runs" '
    NR > 1 { n[$2]++; if ($12 != 0 || $13 != "") bad = 1; if (($2 == "ours" || $2 == "record") && $4 != "yes") bad = 1 }
    END { exit bad || n["stock"] != runs || n["off"] != runs || n["ours"] != runs || n["record"] != runs }' "$out/wakes/runs.tsv" ||
    wrong "a wake is missing, failed, had a wrong page or did not start early: $out/wakes/runs.tsv"
awk -F'\t' 'NR > 1 { n++; if (!($2 > 0) || $3 != 0 || $5 != "") bad = 1 } END { exit bad || n != 3 }' "$out/wakes/checked.tsv" ||
    wrong "a checked wake failed or had a wrong page: $out/wakes/checked.tsv"
awk -F'\t' 'NR > 1 && $4 == "yes" { n++ } NR > 1 && ($6 != 0 || $7 != "same" || $8 != "") { bad = 1 } END { exit bad || n != 2 }' \
    "$out/killed/runs.tsv" || wrong "a machine did not come through the killed storage server: $out/killed/runs.tsv"
# From where virtax's module is first loaded: what the kernel says of the processor at its start is not about a module.
sed -n '/virtax_host: loading/,$p' "$out/kernel.log" >"$out/kernel-since-module.log"
[ -s "$out/kernel-since-module.log" ] || wrong "the kernel's log does not show the module being loaded"
if grep -E 'BUG|WARNING:|Oops|UBSAN|blocked for more than|soft lockup|rcu.*(stall|detected)' "$out/kernel-since-module.log"; then
    wrong "the kernel's log has the lines above"
fi
"$root/install/return.sh"
[ "$bad" = 0 ] || exit 1
note "live: $runs wakes a side and 3 checked ones without a wrong page, 5 forced stops, 2 killed storage servers, the kernel's log is clean"
