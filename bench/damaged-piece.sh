#!/bin/bash
# Acceptance A12, the main row: one MiB of the sleeping machine's memory damaged in a copy of the pool. A machine that
# needs it is stopped, the storage server keeps its process, and the next start boots from the disks, never from the
# old memory. The other rows of A12 (a disk request meets it, a fork, interrupts off, a restarted worker) are not here.
#
# usage: bench/damaged-piece.sh --name SERIES --machine NAME [--runs 5]     NAME made by bench/prepare.sh (web or all)
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

series="" machine="" runs=5
while [ $# -gt 0 ]; do
    case "$1" in
    --name) series=$2 ;;
    --machine) machine=$2 ;;
    --runs) runs=$2 ;;
    *) die "usage: see the head of bench/damaged-piece.sh" ;;
    esac
    shift 2
done
[ -n "$series" ] && [ -n "$machine" ] || die "--name and --machine are needed"
server_only
URL=""
machine=$(id_of "$machine")
out=$results/$series
mkdir -p "$out"
environment "$out"
# shellcheck disable=SC2024 # read as root, written as ourselves
sudo cat "$saved_state.memory-mib" >"$out/memory-mib"
damaged=$(python3 "$root/bench/damage.py" middle "$out/memory-mib")
echo "damaged: MiB $damaged of the pool, the middle of the longest run written by the hibernate" >>"$out/environment.txt"
printf 'run\tside\tcold\tstopped_after_s\tsame_storage_server\tboots_from_disks\tdisk\tnote\n' >"$out/runs.tsv"

boot() { vx machine exec "$machine" -- cat /proc/sys/kernel/random/boot_id; }

one() { # run
    local cold=no before after server started stopped=- same=no disks=no disk=- text="" told=""
    restore_state
    side ours
    vx machine wake "$machine" --wait >/dev/null
    before=$(boot)
    asleep "$machine"
    # The damage goes onto a copy: the saved state is not touched.
    restore_state
    stop_virtax
    sudo python3 "$root/bench/damage.py" flip "$pool" "$damaged"
    start_virtax
    settle
    drop_caches
    cold && cold=yes
    server=$(systemctl show -p MainPID --value virtax-storage.service)
    started=$(date +'%Y-%m-%d %H:%M:%S')
    vx machine wake "$machine" --wait >/dev/null || text="the wake did not succeed"
    # Unless the machine ran with its old memory there is nothing to see: a wake that failed also leaves it not running.
    [ -n "$text" ] || [ "$(boot)" = "$before" ] || text="the wake did not bring the old memory up"
    ask "$machine" /all || note "reading all of the memory did not succeed"
    # The ten seconds of A12 start when the server says the piece is damaged.
    for _ in $(seq 600); do
        told=$(sudo journalctl -u virtax-storage.service --since "$started" -o short-unix | grep -m 1 'is damaged in the pool' | cut -d' ' -f1) || true
        [ -z "$told" ] || break
        sleep 0.1
    done
    if [ -z "$told" ]; then
        text="${text:+$text; }the server did not say a piece is damaged"
    else
        for _ in $(seq 300); do
            [ "$(phase "$machine")" != running ] && { stopped=$(since "$told"); break; }
            sleep 0.2
        done
    fi
    vx machine get "$machine"
    [ "$(systemctl show -p MainPID --value virtax-storage.service)" = "$server" ] && same=yes
    if vx machine start "$machine" --wait >/dev/null && after=$(boot); then
        [ "$after" != "$before" ] && disks=yes
        if vx machine exec "$machine" -- sh -c 'sha256sum -c /root/disk-check.sha256' >/dev/null; then disk=same; else disk=DIFFERS; fi
    else
        text="${text:+$text; }it did not start again"
    fi
    printf '%s\tours\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$cold" "$stopped" "$same" "$disks" "$disk" "$text" >>"$out/runs.tsv"
    vx machine stop "$machine" --force --wait >/dev/null
}

for run in $(seq "$runs"); do
    note "run $run"
    tried "$out/$run.log" one "$run"
    [ "$ran" = 0 ] || printf '%s\tours\t-\t-\t-\t-\t-\t%s\n' "$run" "the run failed: see $run.log" >>"$out/runs.tsv"
done
finished "$out"
cat "$out/runs.tsv"
