#!/bin/bash
# One virtax machine on the emulated computer: it runs a command, sleeps, is woken by a command, sleeps, and is woken
# by a web request from outside. At each step virtax's module says how much of the machine's memory it holds.
# Behaviour only: what is printed has no times in it, because an emulated processor has none worth reading.
#
# usage: emulated/sleep-and-wake.sh [MIB]    memory filled with random bytes inside the machine, 200 unless given
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"
machine=$root/emulated/machine.sh
fill=${1:-200}
port=$((${EARLYRISER_EMULATED_PORT:-22623} + 1))

echo "EMULATED: an x86-64 processor in software. What happens is real virtax; how fast it happens says nothing."
# What a run made is taken away again, also when it fails, so that the next one starts as this one did. What can't be
# is named, and tried again by the next run.
clean() {
    "$machine" ssh 'bash -s' <<'INSIDE'
[ -f ~/virtax/sleeper ] || exit 0
. ~/virtax/environment
. ~/virtax/sleeper
left=0
away() { timeout 300 vx "$@" </dev/null >~/virtax/removed.log 2>&1 || { echo "vx $* failed: $(tail -n 2 ~/virtax/removed.log | paste -sd' ' -)"; left=1; }; }
[ -z "${M:-}" ] || away machine stop "$M" --force --wait
[ -z "${host:-}" ] || away host remove "$host"
if [ -n "${M:-}" ]; then away machine remove "$M" --disks all; elif [ -n "${boot:-}" ]; then away disk remove "$boot"; fi
[ -z "${net:-}" ] || away network remove "$net"
[ "$left" = 1 ] || rm ~/virtax/sleeper
INSIDE
}
clean # what an earlier run could not
trap clean EXIT
"$machine" ssh "FILL=$fill bash -s" <<'INSIDE'
set -euo pipefail
. ~/virtax/environment
# vx says how far it is on standard error; that is shown only when it fails.
vx() { timeout 900 vx "$@" 2>~/virtax/vx.err || { local status=$?; cat ~/virtax/vx.err >&2; return $status; }; }
disk=$(lsblk -no pkname "$(findmnt -no SOURCE /)" | head -n 1)
sectors() { awk -v disk="$disk" '$3 == disk { print $6 }' /proc/diskstats; }
now() { echo "$1: the module holds $(sudo python3 ~/virtax/held.py)"; }
# What a step made the server read from its disk.
reads() { local before; before=$(sectors); "$@" >/dev/null; echo "  read from the server's disk meanwhile: $((($(sectors) - before) / 2048)) MiB"; }
inside() { vx machine exec "$M" -- sh -c "$1"; }


steps() {
    vx version
    echo "module source $(modinfo -F virtax_source virtax_host)"
    now "before"
    net=$(vx network create --name demo --json | jq -r .id)
    echo "net=$net" >~/virtax/sleeper
    boot=$(vx disk from-image docker.io/library/busybox:1.37 --json | jq -r .id)
    echo "boot=$boot" >>~/virtax/sleeper
    vx disk wait "$boot" >/dev/null
    M=$(vx machine create "$boot" --name sleeper --memory 512MiB --net "eth0=$net" --wait --json -- \
        sh -c 'mkdir -p /www && echo "the sleeper answers" >/www/index.html && exec httpd -f -p 8080 -h /www' | jq -r .id)
    echo "M=$M" >>~/virtax/sleeper
    host=$(vx host create sleeper.example.com --to "$M:8080" --wakes --json | jq -r .id)
    echo "host=$host" >>~/virtax/sleeper

    echo "a command inside the machine says: $(inside 'uname -sr; echo hello from a virtax machine' | paste -sd, -)"
    before=$(inside "dd if=/dev/urandom of=/dev/shm/fill bs=1M count=$FILL 2>/dev/null; sha256sum </dev/shm/fill; cat /proc/sys/kernel/random/boot_id" | paste -sd' ' -)
    echo "before='$before'" >>~/virtax/sleeper
    now "running, $FILL MiB filled with random bytes"

    vx machine hibernate "$M" --wait >/dev/null
    now "asleep"
    sleep 30
    now "asleep, a while later"
    sync; echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null
    reads vx machine wake "$M" --wait
    now "woken, as soon as vx says it runs"
    after=$(inside "sha256sum </dev/shm/fill; cat /proc/sys/kernel/random/boot_id" | paste -sd' ' -)
    [ "$before" = "$after" ] || { echo "WRONG: the machine's memory or its boot is another one: $before / $after"; exit 1; }
    echo "  the same bytes, and the same boot of the machine"

    vx machine hibernate "$M" --wait >/dev/null
    now "asleep again"
}
steps </dev/null # not from this script, which vx would read the rest of
INSIDE

# The ingress node may still be getting the host's certificate.
answer=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
    if answer=$(curl -ks -m 60 --resolve "sleeper.example.com:$port:127.0.0.1" -w '(HTTP %{http_code})' "https://sleeper.example.com:$port/"); then break; fi
    sleep 5
done
echo "a web request from outside gets: $(echo "$answer" | paste -sd' ' -)"
[[ $answer == *"the sleeper answers"* ]] || die "the request did not get the machine's page"
"$machine" ssh 'bash -s' <<'INSIDE'
. ~/virtax/environment
. ~/virtax/sleeper
echo "after it the machine is $(vx machine get "$M" --json </dev/null | jq -r .phase), and the module holds $(sudo python3 ~/virtax/held.py)"
after=$(timeout 300 vx machine exec "$M" -- sh -c 'sha256sum </dev/shm/fill; cat /proc/sys/kernel/random/boot_id' </dev/null 2>~/virtax/vx.err | paste -sd' ' -)
[ -n "$after" ] || { echo "the machine gives no answer to a command: $(cat ~/virtax/vx.err)"; exit 1; }
[ "$before" = "$after" ] || { echo "WRONG: the machine's memory or its boot is another one: $before / $after"; exit 1; }
echo "  the same bytes, and the same boot of the machine"
INSIDE
