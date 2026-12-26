#!/bin/bash
# Makes the machine a series wakes, hibernates it and saves virtax's whole state, which every run then starts from.
#
# usage: bench/prepare.sh --machine NAME --workload web|db|all --gib N [--host HOSTNAME] [--record] [--seed S]
#   web, all   a busybox machine running guest/check, which fills N GiB with pages that can be checked
#   db         PostgreSQL with pgbench's tables, about N GiB of them read once so that they are in memory
#   --host     a host of this name that wakes the machine on a request (web's first answer as a visitor sees it)
#   --record   also wake it once with ours, so that the saved state holds the record of the pages it used
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

name="" workload="" gib="" host="" record="" seed=1
while [ $# -gt 0 ]; do
    case "$1" in
    --machine) name=$2 ;;
    --workload) workload=$2 ;;
    --gib) gib=$2 ;;
    --host) host=$2 ;;
    --seed) seed=$2 ;;
    --record) record=1; shift; continue ;;
    *) die "usage: bench/prepare.sh --machine NAME --workload web|db|all --gib N [--host HOSTNAME] [--record] [--seed S]" ;;
    esac
    shift 2
done
[ -n "$name" ] && [ -n "$gib" ] || die "--machine and --gib are needed"
[[ $workload =~ ^(web|db|all)$ ]] || die "--workload is web, db or all"
server_only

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
vx machine create "$disk" --name "$name" --memory "$((gib * 1024 + 1024))MiB" --net "eth0=$network" "${extra[@]}" \
    --wait -- "${command[@]}" >/dev/null
note "machine $name is running"

inside() { vx machine exec "$name" -- sh -c "$1"; }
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
    inside "pgbench -U postgres -i -q -s $((gib * 60)) postgres"
    inside "psql -U postgres -qtc 'select count(*) from pgbench_accounts' postgres"
    disk_check=1
else
    gcc -static -O2 -Wall -Wextra -Werror -o "$work/guest-check" "$root/guest/check.c"
    vx machine fs write "$name" /usr/bin/check --input "$work/guest-check" --mode 755 >/dev/null
    inside "nohup /usr/bin/check serve 8080 $((gib * 1024)) $seed >/tmp/check.log 2>&1 &"
    wait_inside "the memory to be filled" 'grep -q serving /tmp/check.log'
    inside 'dd if=/dev/urandom of=/root/disk-check bs=1M count=64 2>/dev/null && sha256sum /root/disk-check >/root/disk-check.sha256 && sync'
fi
[ -z "$host" ] || vx host create "$host" --to "$name:8080" --wakes >/dev/null

# Which MiB of the pool the sleeping machine's memory went to, for bench/damaged-piece.sh.
sudo python3 "$root/bench/damage.py" hashes "$pool" "$work/pool-before"
asleep "$name" || die "the machine does not sleep cleanly"
sudo python3 "$root/bench/damage.py" hashes "$pool" "$work/pool-after"
python3 "$root/bench/damage.py" changed "$work/pool-before" "$work/pool-after" >"$work/memory-mib"

if [ -n "$record" ]; then
    "$root/install/install.sh" --early-wake on
    vx machine wake "$name" --wait >/dev/null
    URL="" ask "$name" /all >/dev/null
    for _ in $(seq 600); do all_arrived && break; sleep 1; done
    asleep "$name" || die "the machine does not sleep cleanly after the wake that records"
    "$root/install/return.sh"
fi
save_state
sudo cp "$work/memory-mib" "$saved_state.memory-mib"
note "saved: $name, $workload, $gib GiB${disk_check:+ (no disk check file in a db machine)}. Machine id: $(vx machine get "$name" --json | jq -r .id)"
