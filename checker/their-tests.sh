#!/bin/bash
# Loads the module that tools/build-module.sh left in work/out and runs virtax's own suite for it, one test at a time,
# as virtax's rig does (worker/kernel/try/in-vm). Then unloads the module and reads the kernel's log for anything a
# module must never cause. A virtual machine or a server you can lose: a mistake in a kernel module takes the machine
# down.
#
# usage: checker/their-tests.sh [--into DIRECTORY] [--against TABLE] [FILTER...]
#   --into     where the log, the table and the environment go (work/their-tests unless given)
#   --against  a table of an earlier run: a test that failed there may fail here too, and nothing else may
#   FILTER     names or parts of names of tests; every test unless given
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"

into=$work/their-tests against="" filters=()
while [ $# -gt 0 ]; do
    case "$1" in
    --into) into=$2; shift 2 ;;
    --against) against=$2; shift 2 ;;
    --*) die "usage: checker/their-tests.sh [--into DIRECTORY] [--against TABLE] [FILTER...]" ;;
    *) filters+=("$1"); shift ;;
    esac
done
out=$work/out
[ -f "$out/virtax_host.ko" ] || die "no module yet: run tools/build-module.sh"
mkdir -p "$into" && into=$(cd "$into" && pwd)

if grep -q '^virtax_host ' /proc/modules; then
    sudo rmmod virtax_host || die "virtax's module is loaded and in use: this is not a machine to test on"
fi
away=/var/tmp/earlyriser-away # a real disk: pages are put away there with direct reads and writes, which tmpfs refuses
sudo mkdir -p "$away"
# However this ends, the module and the directory do not stay behind.
trap 'sudo rmmod virtax_host 2>/dev/null || true; sudo rm -rf "$away"' EXIT
rm -f "$into"/{suite.log,kernel.log,table.tsv,kmemleak.log}
{
    cat "$out/built.txt"
    echo "running $(uname -r) $(uname -m), $(nproc) processors, $(awk '/MemTotal/ { print int($2 / 1024) }' /proc/meminfo) MiB"
    echo "module sha256 $(sha256sum "$out/virtax_host.ko" | cut -d' ' -f1)"
    echo "filters ${filters[*]:-none}"
    echo "started $(date -u +%FT%TZ), load $(cut -d' ' -f1-3 /proc/loadavg)"
} >"$into/environment.txt"

mark="earlyriser: their tests start $(date +%s%N)"
echo "$mark" | sudo tee /dev/kmsg >/dev/null
# Followed from the start: the kernel's own buffer is small, and a long run pushes the first lines out of it.
sudo dmesg --follow >"$into/kernel.all" 2>/dev/null &
follower=$!
sudo insmod "$out/virtax_host.ko"
status=0
# shellcheck disable=SC2024 # the log is ours, not root's
sudo env VIRTAX_TRY_QUIET=1 VIRTAX_TRY_DIR=/tmp VIRTAX_TRY_AWAY_DIR="$away" \
    "$out/memory-test" --ignored --nocapture --test-threads 1 "${filters[@]}" >"$into/suite.log" 2>&1 || status=$?
echo "ended $(date -u +%FT%TZ), exit $status, load $(cut -d' ' -f1-3 /proc/loadavg)" >>"$into/environment.txt"
"$root/checker/suite_table.py" "$into/suite.log" >"$into/table.tsv"
head -n 1 "$into/table.tsv"

bad=0
wrong() { say "$*"; bad=1; }
sudo rmmod virtax_host || wrong "the module cannot be unloaded after the suite: something still holds it"
if [ -e /sys/kernel/debug/kmemleak ]; then # a kernel built to look for lost memory; Ubuntu's own is not
    for _ in 1 2; do echo scan | sudo tee /sys/kernel/debug/kmemleak >/dev/null; sleep 5; done
    # shellcheck disable=SC2024 # as above
    sudo cat /sys/kernel/debug/kmemleak >"$into/kmemleak.log"
    ! grep -q '^unreferenced object' "$into/kmemleak.log" || wrong "the kernel found memory nobody holds: $into/kmemleak.log"
fi
sleep 1
sudo pkill -P "$follower" 2>/dev/null || true
sudo kill "$follower" 2>/dev/null || true
wait "$follower" 2>/dev/null || true
awk -v mark="$mark" 'index($0, mark) { on = 1 } on' "$into/kernel.all" >"$into/kernel.log"
rm "$into/kernel.all"
[ -s "$into/kernel.log" ] || wrong "the kernel's log of this run is empty, so nothing is known about it"
if grep -E 'BUG|WARNING:|Oops|KASAN|KCSAN|UBSAN|possible (circular|recursive) locking|blocked for more than|soft lockup|rcu.*(stall|detected)' "$into/kernel.log"; then
    wrong "the kernel's log has the lines above: $into/kernel.log"
fi
check=(--check)
[ -z "$against" ] || check+=(--against "$against")
"$root/checker/suite_table.py" "$into/suite.log" "${check[@]}" "${filters[@]}" || bad=1
[ "$status" -eq 0 ] || [ "$status" -eq 101 ] || wrong "the suite ended with $status, which is no way for it to end"
exit "$bad"
