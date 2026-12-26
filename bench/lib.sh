# Sourced by the bench scripts: virtax through vx, the saved state every run starts from, cold, the two sides, and the
# raw log. These run on a server of one node that holds nothing else: they stop virtax, put back its whole state and
# swap its module. They refuse to run unless EARLYRISER_BENCH_SERVER=yes says the server is one to lose.
#
# vx needs VIRTAX_API and VIRTAX_API_KEY in the environment, as after virtax-install.
# shellcheck shell=bash disable=SC2034
# shellcheck source=../tools/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/../tools/common.sh"

virtax_state=/var/lib/virtax
saved_state=/var/lib/virtax.saved
pool=$virtax_state/pool.img
results=${BENCH_RESULTS:-$root/results/server}

server_only() {
    [ "${EARLYRISER_BENCH_SERVER:-}" = yes ] ||
        die "this stops virtax and puts its whole state back: only on a server to lose. Then: export EARLYRISER_BENCH_SERVER=yes"
    local tool
    for tool in "${VX:-vx}" jq curl python3 fincore; do
        command -v "$tool" >/dev/null || die "the bench needs $tool"
    done
}

vx() { timeout "${VX_TIMEOUT:-900}" "${VX:-vx}" "$@" </dev/null; }
now() { date +%s.%N; }
since() { awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.3f", b - a }'; }
note() { printf '%s %s\n' "$(date -u +%T.%3N)" "$*"; }
phase() { vx machine get "$1" --json | jq -r .phase; }

held() { sudo python3 "$root/tools/held.py" --json; }
holds_nothing() { held | jq -e '.regions == 0 and .layers == 0' >/dev/null; }

arriving() {
    # Stock's module has no such call: nothing ever comes in while a machine runs.
    if [ "$(cat /sys/module/virtax_host/parameters/abi)" = 3 ]; then
        sudo python3 "$root/bench/arriving.py" --json
    else
        echo '{"declared": 0, "arrived": 0, "waiting": 0, "waits": 0, "turned_away": 0, "layers": 0, "longest_ms": 0, "failed": 0}'
    fi
}
all_arrived() { arriving | jq -e '.arrived >= .declared' >/dev/null; }

# Hibernates a machine and waits until the module holds nothing of anything.
asleep() {
    [ "$(phase "$1")" = hibernated ] || vx machine hibernate "$1" --wait >/dev/null
    local try
    for try in $(seq 120); do
        holds_nothing && return 0
        sleep 1
    done
    say "the module still holds something after $try seconds: $(held)"
    return 1
}

virtax_units() { systemctl list-units --type=service --state=loaded 'virtax-*' --plain --no-legend | awk '{ print $1 }'; }
stop_virtax() { virtax_units | xargs -r sudo systemctl stop; }
start_virtax() {
    sudo systemctl start virtax-storage.service
    virtax_units | xargs -r sudo systemctl start
    local try
    for try in $(seq 120); do
        vx node list >/dev/null 2>&1 && return 0
        sleep 1
    done
    die "virtax did not answer $try seconds after it was started"
}

save_state() {
    holds_nothing || die "save the state with every machine hibernated"
    stop_virtax
    sudo rm -rf "$saved_state"
    sudo cp -a --sparse=always --reflink=auto "$virtax_state" "$saved_state"
    start_virtax
}

restore_state() {
    sudo test -d "$saved_state" || die "no saved state: run bench/prepare.sh first"
    holds_nothing || die "a machine still runs, or the module holds something: hibernate it before the state is put back"
    stop_virtax
    sudo rm -rf "$virtax_state.next" "$virtax_state.old"
    sudo cp -a --sparse=always --reflink=auto "$saved_state" "$virtax_state.next"
    sudo mv "$virtax_state" "$virtax_state.old"
    sudo mv "$virtax_state.next" "$virtax_state"
    sudo rm -rf "$virtax_state.old"
    start_virtax
}

# stock: virtax's own, by return.sh. ours: installed, early wake on. record: ours, with the record of used pages kept.
# off: installed, early wake off. EARLY_READS, when set, goes to the installer.
side() {
    local extra=()
    [ -z "${EARLY_READS:-}" ] || extra=(--early-reads "$EARLY_READS")
    case "$1" in
    stock) "$root/install/return.sh" ;;
    ours | record | off)
        local early=on
        [ "$1" != off ] || early=off
        "$root/install/install.sh" --early-wake "$early" "${extra[@]}"
        ;;
    *) die "no such side: $1 (stock, ours, record, off)" ;;
    esac
    # The record is what the machine used at its earlier wakes: without it, "ours" knows nothing of them.
    if [ "$1" != record ]; then
        sudo rm -rf "$virtax_state/worker/used-before"
    elif ! sudo test -d "$virtax_state/worker/used-before"; then
        die "the saved state has no record: bench/prepare.sh --record"
    fi
}

drop_caches() {
    sync
    echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null
}

# Cold: the module holds nothing and none of the pool file is in the page cache.
cold() {
    holds_nothing && [ "$(sudo fincore --noheadings --output PAGES "$pool" 2>/dev/null | tr -d ' ')" = 0 ]
}

# One server, one disk, one version: stated beside every table.
environment() { # directory
    {
        echo "date $(date -u +%FT%TZ)"
        echo "kernel $(uname -r) $(uname -m), $(nproc) processors, $(awk '/MemTotal/ { printf "%.1f", $2 / 1048576 }' /proc/meminfo) GiB"
        echo "virtualization $(systemd-detect-virt || true) (the machines are then nested when this is not none)"
        echo "virtax $VIRTAX_RELEASE $VIRTAX_COMMIT"
        echo "early riser $(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)"
        echo "state on $(df --output=source,fstype "$virtax_state" | tail -n 1)"
        disk_speed
    } >"$1/environment.txt"
}

# 1 MiB reads of the pool file itself, past the page cache, one and 32 at a time.
disk_speed() {
    if ! command -v fio >/dev/null; then
        echo "disk speed not measured: fio is not installed"
        return
    fi
    local depth
    for depth in 1 32; do
        sudo fio --name=pool --filename="$pool" --readonly --direct=1 --rw=read --bs=1M --size=1G --ioengine=libaio \
            --iodepth="$depth" --output-format=json |
            jq -r --arg depth "$depth" '"disk: 1 MiB reads, \($depth) at a time: \(.jobs[0].read.bw / 1024 | floor) MiB/s"'
    done
}

# The page checker inside the machine: through the host that wakes it when URL is set, else by vx exec.
ask() { # machine path
    if [ -n "${URL:-}" ]; then
        curl --silent --show-error --fail --insecure --max-time 900 "$URL$2"
    else
        vx machine exec "$1" -- wget -qO- "http://127.0.0.1:8080$2"
    fi
}

# Prints "0 1 2 ..." of the runs and sides in an order fixed by the seed: each side the same number of times.
shuffled() { # runs seed sides...
    python3 -c '
import random, sys
runs, seed, sides = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3:]
order = [f"{run} {side}" for run in range(1, runs + 1) for side in sides]
random.Random(seed).shuffle(order)
print("\n".join(order))' "$@"
}
