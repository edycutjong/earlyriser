#!/bin/bash
# Makes the machine a series wakes, hibernates it and saves virtax's whole state, which every run then starts from.
#
# usage: bench/prepare.sh --machine NAME --workload web|db|all --gib N [--host HOSTNAME] [--record] [--seed S]
#                         [--data-gib D]
#   web, all   a busybox machine running guest/check, which fills N GiB with pages that can be checked
#   db         PostgreSQL with pgbench's tables at scale 60 a GiB of --data-gib (N unless given), read once; its
#              machine has N+1 GiB of memory and N of shared buffers
#   --host     a host of this name that wakes the machine on a request (web's first answer as a visitor sees it)
#   --record   also wake it once with ours, so that the saved state holds the record of the pages it used
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

name="" workload="" gib="" host="" record="" seed=1 data=""
while [ $# -gt 0 ]; do
    case "$1" in
    --machine) name=$2 ;;
    --workload) workload=$2 ;;
    --gib) gib=$2 ;;
    --host) host=$2 ;;
    --seed) seed=$2 ;;
    --data-gib) data=$2 ;;
    --record) record=1; shift; continue ;;
    *) die "usage: see the head of bench/prepare.sh" ;;
    esac
    shift 2
done
[ -n "$name" ] && [ -n "$gib" ] || die "--machine and --gib are needed"
[[ $workload =~ ^(web|db|all)$ ]] || die "--workload is web, db or all"
server_only
data=${data:-$gib}

# Prepared with virtax's own programs, so that the state every side starts from is one virtax made.
"$root/install/return.sh"
[ -z "$(vx machine list --name "$name" --json | jq -r '.machines[].id')" ] || die "there is a machine named $name already"
mkdir -p "$work"
network=$(vx network list --json | jq -r '.. | objects | select(.name? == "bench") | .id' | head -n 1)
[ -n "$network" ] || network=$(vx network create --name bench --json | jq -r .id)

image=docker.io/library/busybox:1.37
command=(sh -c 'exec sleep 2147483647')
extra=()
if [ "$workload" = db ]; then
    image=docker.io/library/postgres:17
    command=(docker-entrypoint.sh postgres -c "shared_buffers=${gib}GB")
    extra=(--env POSTGRES_HOST_AUTH_METHOD=trust)
fi
disk=$(vx disk from-image "$image" --json | jq -r .id)
vx disk wait "$disk" >/dev/null
# A disk made from an image is as large as what is in it: room for the check's file, or for the database.
vx disk grow "$disk" "$((8 + data * 2))G" >/dev/null
vx disk wait "$disk" >/dev/null
# virtax takes a machine's id: a name may be had by many.
id=$(vx machine create "$disk" --name "$name" --memory "$((gib * 1024 + 1024))MiB" --net "eth0=$network" "${extra[@]}" \
    --wait --json -- "${command[@]}" | jq -er .id)
note "machine $name, id $id, is running"

inside() { vx machine exec "$id" -- sh -c "$1"; }
wait_inside() { # what, command
    local try
    for try in $(seq 600); do
        inside "$2" >/dev/null 2>&1 && return 0
        sleep 1
    done
    die "waited $try seconds inside the machine for $1"
}

if [ "$workload" = db ]; then
    wait_inside "PostgreSQL" 'pg_isready -U postgres'
    VX_TIMEOUT=7200 inside "pgbench -U postgres -i -q -s $((data * 60)) postgres"
    inside "psql -U postgres -qtc 'select count(*) from pgbench_accounts' postgres"
    disk_check=1
else
    gcc -static -O2 -Wall -Wextra -Werror -o "$work/guest-check" "$root/guest/check.c"
    vx machine fs write "$id" /usr/bin/check --input "$work/guest-check" --mode 755 >/dev/null
    inside "nohup /usr/bin/check serve 8080 $((gib * 1024)) $seed >/tmp/check.log 2>&1 &"
    wait_inside "the memory to be filled" 'grep -q serving /tmp/check.log'
    inside 'dd if=/dev/urandom of=/root/disk-check bs=1M count=64 2>/dev/null && sha256sum /root/disk-check >/root/disk-check.sha256 && sync'
fi
[ -z "$host" ] || vx host create "$host" --to "$id:8080" --wakes >/dev/null

# Which MiB of the pool the sleeping machine's memory went to, for bench/damaged-piece.sh.
sudo python3 "$root/bench/damage.py" hashes "$pool" "$work/pool-before"
asleep "$id" || die "the machine does not sleep cleanly"
sudo python3 "$root/bench/damage.py" hashes "$pool" "$work/pool-after"
python3 "$root/bench/damage.py" changed "$work/pool-before" "$work/pool-after" >"$work/memory-mib"

if [ -n "$record" ]; then
    "$root/install/install.sh" --early-wake on
    vx machine wake "$id" --wait >/dev/null
    # The record is what a wake used: the workload's own first request, not a read of everything.
    case "$workload" in
    web) URL="" ask "$id" / >/dev/null ;;
    all) URL="" ask "$id" /all >/dev/null ;;
    db) inside "psql -U postgres -qtAc 'select abalance from pgbench_accounts where aid = 1' postgres" >/dev/null ;;
    esac
    all_here || die "not all memory came in the wake that records"
    asleep "$id" || die "the machine does not sleep cleanly after the wake that records"
    "$root/install/return.sh"
fi
save_state
sudo cp "$work/memory-mib" "$saved_state.memory-mib"
note "saved: $name, id $id, $workload, $gib GiB${disk_check:+ (no disk check file in a db machine)}"
