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
    type -P "${VX:-vx}" >/dev/null || die "the bench needs vx" # type -P: the function below is not the program
    local tool
    for tool in jq curl python3 fincore gcc; do
        command -v "$tool" >/dev/null || die "the bench needs $tool"
    done
}

vx() { timeout "${VX_TIMEOUT:-900}" "${VX:-vx}" "$@" </dev/null; }
now() { date +%s.%N; }
since() { awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.3f", b - a }'; }
# From bash's own clock: Ubuntu 26.04's date (uutils 0.10.0) drops the zeros at the front of %3N, and 16.008 becomes 16.885.
note() {
    local at=$EPOCHREALTIME
    local part=${at##*[.,]}
    TZ=UTC printf '%(%T)T.%s %s\n' "${at%%[.,]*}" "${part:0:3}" "$*"
}
phase() { vx machine get "$1" --json | jq -r .phase; }

held() { sudo python3 "$root/tools/held.py" --json; }
holds_nothing() { held | jq -e '.regions == 0 and .layers == 0 and .put_away == 0' >/dev/null; }

# virtax takes a machine's id, and many machines may share a name.
id_of() { # name-or-id
    local found
    found=$(vx machine list --name "$1" --json | jq -r '.machines[].id')
    case "$(grep -c . <<<"$found")" in
    1) echo "$found" ;;
    0) vx machine get "$1" --json | jq -er .id || die "no machine $1" ;;
    *) die "several machines are named $1: give the id" ;;
    esac
}

# The layers the storage server says it has brought with machines running over them, since a time.
brought_since() { # 'YYYY-MM-DD HH:MM:SS'
    sudo journalctl -u virtax-storage.service --since "$1" -o cat | sed 's/\x1b\[[0-9;]*m//g' |
        sed -n 's/.*a layer of memory was brought with machines running over it.*layer=\([^ ]*\).*/\1/p'
}

# What has come and is coming, as one JSON object (bench/arriving.py). With a time: also the layers that have become
# whole since, which the module counts only when asked by name.
arriving() { # [since]
    # Stock's module has no such call: nothing ever comes in while a machine runs.
    if [ "$(cat /sys/module/virtax_host/parameters/abi)" != 3 ]; then
        echo '{"declared": 0, "arrived": 0, "waiting": 0, "waits": 0, "turned_away": 0, "layers": 0, "unfinished": 0, "longest_ms": 0, "failed": 0}'
        return
    fi
    local names=()
    [ -z "${1:-}" ] || mapfile -t names < <(brought_since "$1")
    sudo python3 "$root/bench/arriving.py" --json "${names[@]}"
}

# Waits until no layer is on its way. Fails when one was given up, or after the seconds given (600).
all_here() { # [seconds]
    local state until=$((SECONDS + ${1:-600}))
    while [ "$SECONDS" -lt "$until" ]; do
        state=$(arriving "")
        note "arriving: $state"
        jq -e '.failed == 0' <<<"$state" >/dev/null || return 1
        jq -e '.unfinished == 0' <<<"$state" >/dev/null && return 0
        sleep 0.1
    done
    return 1
}

# The wrong pages of guest/check's answer to /all, or "failed" for anything that is not that answer.
wrong_of() { awk '$1 == "pages" && $3 == "wrong" && NF >= 4 { print $4; found = 1 } END { if (!found) print "failed" }' <<<"$1"; }

# One run of a series, so that a run that fails is written down and the series goes on. `ran` is its status. (With
# `||` or `if` around it, bash would switch `set -e` off inside the run: so the status is taken from the pipe.)
tried() { # log command...
    local log=$1
    shift
    set +e
    (set -e; "$@") 2>&1 | tee "$log"
    ran=${PIPESTATUS[0]}
    set -e
    [ "$ran" = 0 ] || stop_running
}

stop_running() {
    local id
    for id in $(vx machine list --json | jq -r '.machines[] | select(.phase == "running" or .phase == "paused") | .id'); do
        note "stopping $id, left by a run that failed"
        vx machine stop "$id" --force --wait >/dev/null || true
    done
}

# Hibernates a machine and waits until the module holds nothing of anything.
asleep() {
    local state
    state=$(vx machine get "$1" --json)
    # A wake asked for and not yet done (a request through the host that was given up after 10 s): let it finish.
    if jq -e '.phase != "running" and .wanted == "running"' <<<"$state" >/dev/null; then
        vx machine wait "$1" running >/dev/null
    fi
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
    local try
    for try in $(seq 120); do
        holds_nothing && break
        [ "$try" -lt 120 ] || die "a machine still runs, or the module holds something: hibernate it before the state is put back"
        sleep 1
    done
    stop_virtax
    if mountpoint -q "$virtax_state"; then # a filesystem of its own can't be moved aside
        sudo find "$virtax_state" -mindepth 1 -delete
        sudo cp -a --sparse=always --reflink=auto "$saved_state/." "$virtax_state/"
    else
        sudo rm -rf "$virtax_state.next" "$virtax_state.old"
        sudo cp -a --sparse=always --reflink=auto "$saved_state" "$virtax_state.next"
        sudo mv "$virtax_state" "$virtax_state.old"
        sudo mv "$virtax_state.next" "$virtax_state"
        sudo rm -rf "$virtax_state.old"
    fi
    start_virtax
}

# stock: virtax's own, by return.sh. ours: installed, early wake on. record: ours, with the record of used pages kept.
# off: installed, early wake off. EARLY_READS goes to the installer; without it the default, 8, is set each time, so that
# a series never runs with what an earlier one left behind.
side() {
    case "$1" in
    stock) "$root/install/return.sh" ;;
    ours | record | off)
        local early=on
        [ "$1" != off ] || early=off
        "$root/install/install.sh" --early-wake "$early" --early-reads "${EARLY_READS:-8}"
        note "side $1: early_wake $early, early_reads ${EARLY_READS:-8}"
        ;;
    *) die "no such side: $1 (stock, ours, record, off)" ;;
    esac
    # The record is what the machine used at its earlier wakes: without it, "ours" knows nothing of them.
    if [ "$1" != record ]; then
        sudo rm -rf "$virtax_state/worker/used-before"
    elif ! sudo test -d "$virtax_state/worker/used-before"; then
        die "the saved state has no record: bench/prepare.sh --record"
    fi
    settle
}

# Every side gets the same start: both services up for 15 s at least. Install and return restart them, and a side that
# is there already is not restarted.
settle() {
    local unit since try
    for unit in virtax-storage virtax-worker; do
        for try in $(seq 120); do
            since=$(systemctl show -p ActiveEnterTimestampMonotonic --value "$unit.service")
            if systemctl is-active --quiet "$unit.service" &&
                awk -v since="$since" '{ exit !($1 - since / 1000000 >= 15) }' /proc/uptime; then
                break
            fi
            [ "$try" -lt 120 ] || die "$unit does not stay up"
            sleep 1
        done
    done
    vx node list >/dev/null
}

drop_caches() {
    sync
    echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null
}

# Cold: the module holds nothing, no pinned copy of a layer lies on the worker's disk (virtax reads that before the
# pool), and none of the pool file is in the page cache.
cold() {
    holds_nothing && [ -z "$(sudo find "$virtax_state/storage/memory" -type f 2>/dev/null)" ] &&
        [ "$(sudo fincore --noheadings --output PAGES "$pool" 2>/dev/null | tr -d ' ')" = 0 ]
}

# One server, one disk, one version: stated beside every table.
environment() { # directory
    # The disk and the CPU all through the series, beside its table.
    if command -v iostat >/dev/null; then
        iostat -xt 5 >"$1/iostat.log" &
        iostat_pid=$!
        trap 'kill "$iostat_pid" 2>/dev/null || true' EXIT
    fi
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

# The end of a series: the disk once more.
finished() { # directory
    { echo "after the series, $(date -u +%FT%TZ):"; disk_speed; } >>"$1/environment.txt"
}

# 1 MiB reads of the pool file itself, past the page cache, one and 32 at a time.
disk_speed() {
    if ! command -v fio >/dev/null; then
        echo "disk speed not measured: fio is not installed"
        return
    fi
    # The pool file is sparse, and reading a hole reads no disk: read where a machine's memory lies.
    local depth offset size
    if ! sudo test -f "$saved_state.memory-mib"; then
        echo "disk speed not measured: no machine's memory is in the pool yet (bench/prepare.sh)"
        return
    fi
    # The longest run of the machine's memory, and no more of it than 1 GiB.
    read -r offset size < <(sudo cat "$saved_state.memory-mib" | python3 "$root/bench/damage.py" longest /dev/stdin)
    [ "$size" -le 1024 ] || size=1024
    for depth in 1 32; do
        sudo fio --name=pool --filename="$pool" --readonly --direct=1 --rw=read --bs=1M --offset="${offset}M" --size="${size}M" --ioengine=libaio \
            --iodepth="$depth" --output-format=json |
            jq -r --arg depth "$depth" '"disk: 1 MiB reads from MiB '"$offset"' of the pool, \($depth) at a time: \(.jobs[0].read.bw / 1024 | floor) MiB/s"'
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
