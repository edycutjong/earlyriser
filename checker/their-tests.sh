#!/bin/bash
# Loads the module that tools/build-module.sh left in work/out and runs virtax's own suite for it, one test at a time,
# as virtax's rig does (worker/kernel/try/in-vm). Then unloads the module and reads the kernel's log for anything a
# module must never cause. A virtual machine or a server you can lose: a mistake in a kernel module takes the machine
# down.
#
# usage: checker/their-tests.sh [--into DIRECTORY] [--against TABLE] [FILTER...]
#   --into     where the log, the table and the environment go (work/their-tests unless given); what an earlier run
#              left there is moved aside, never overwritten
#   --against  a table of an earlier run: a test that failed there may fail here too, and nothing else may
#   FILTER     names or parts of names of tests; every test of virtax's unless given
#
# EARLYRISER_STALL_SECONDS (1500, as in virtax's rig): a suite that takes longer is taken for stuck. Then the stacks of
# its threads go into stuck.log, and it is killed.
# shellcheck disable=SC2024,SC2329 # leave() is called by a trap; what root's programs print goes into files of ours, on purpose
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
kept=$(mktemp -d)
if [ -n "$against" ]; then cp "$against" "$kept/before.tsv" || die "no table $against"; fi
if [ -e "$into/environment.txt" ]; then
    mv "$into" "$into.$(date -u -r "$into/environment.txt" +%Y%m%dT%H%M%SZ)"
fi
mkdir -p "$into" && into=$(cd "$into" && pwd)

if grep -q '^virtax_host ' /proc/modules; then
    sudo rmmod virtax_host || die "virtax's module is loaded and in use: this is not a machine to test on"
fi
away=/var/tmp/earlyriser-away # a real disk: pages are put away there with direct reads and writes, which tmpfs refuses
sudo mkdir -p "$away"
{
    cat "$out/built.txt"
    echo "running $(uname -r) $(uname -m), $(nproc) processors, $(awk '/MemTotal/ { print int($2 / 1024) }' /proc/meminfo) MiB"
    echo "module sha256 $(sha256sum "$out/virtax_host.ko" | cut -d' ' -f1)"
    echo "filters ${filters[*]:-none}"
    echo "started $(date -u +%FT%TZ), load $(cut -d' ' -f1-3 /proc/loadavg)"
} >"$into/environment.txt"

mark="earlyriser: their tests $(date +%s%N)"
note() { echo "$mark $1" | sudo tee /dev/kmsg >/dev/null; }
follower="" suite=""
# One test asks that free memory does not shrink. Linux does not count the free pages it keeps in a list for each
# processor, and lets those lists grow to more than 1 GiB while the suite runs, so the test failed now and then with
# virtax's own module too (results/module/x86-64/free-memory.txt). With the lists held small for the run, free memory
# says what is free, and a leak still shows.
lists=/proc/sys/vm/percpu_pagelist_high_fraction lists_before=""
# The kernel's lines of this run, from its mark on.
kernel_log() {
    [ -n "$follower" ] || return 0
    sleep 1
    sudo pkill -P "$follower" 2>/dev/null || true
    sudo kill "$follower" 2>/dev/null || true
    follower=""
    awk -v mark="$mark start" 'index($0, mark) { on = 1 } on' "$into/kernel.all" >"$into/kernel.log"
    rm "$into/kernel.all"
}
# Root's process under sudo, or sudo itself where it stays in between.
kill_suite() { sudo pkill -KILL -P "$suite" 2>/dev/null || true; sudo kill -KILL "$suite" 2>/dev/null || true; }
# However this ends, what the kernel said is kept, and nothing stays behind that can be taken away.
leave() {
    [ -z "$suite" ] || kill_suite
    kernel_log
    sudo rmmod virtax_host 2>/dev/null || true
    [ -z "$lists_before" ] || echo "$lists_before" | sudo tee "$lists" >/dev/null
    sudo rm -rf "$away"
    rm -rf "$kept"
}
trap leave EXIT
trap 'exit 130' INT TERM

# The tests our patches add stand in one file of the same program; checker/our-tests.sh runs those.
choice=("${filters[@]}")
[ ${#filters[@]} -gt 0 ] || choice=(--skip arriving::)

if [ -f "$lists" ]; then
    lists_before=$(cat "$lists")
    echo 100000 | sudo tee "$lists" >/dev/null
    echo "percpu_pagelist_high_fraction $(cat "$lists") for the suite, $lists_before before" >>"$into/environment.txt"
fi

bad=0
wrong() { say "$*"; bad=1; }
note start
# Followed from the start: the kernel's own buffer is small, and a long run pushes the first lines out of it.
sudo dmesg --follow >"$into/kernel.all" 2>/dev/null &
follower=$!
sudo insmod "$out/virtax_host.ko"
status=0 limit=$((SECONDS + ${EARLYRISER_STALL_SECONDS:-1500}))
# Five of the tests ask for memory of the module's that may be executed. Where /dev is mounted noexec, as on Amazon's
# machines, the kernel refuses that before the module is asked, so the suite then gets a view of /dev of its own.
view=()
if findmnt --noheadings --output OPTIONS /dev | grep -qw noexec; then
    # shellcheck disable=SC2016 # the inner shell's own
    view=(unshare --mount sh -c 'mount -o remount,bind,exec /dev && exec "$@"' _)
    echo "/dev is noexec here; for the suite alone it isn't" >>"$into/environment.txt"
fi
sudo "${view[@]}" env VIRTAX_TRY_QUIET=1 VIRTAX_TRY_DIR=/tmp VIRTAX_TRY_AWAY_DIR="$away" \
    "$out/memory-test" --ignored --nocapture --test-threads 1 "${choice[@]}" >"$into/suite.log" 2>&1 &
suite=$!
running() { [ -d "/proc/$suite" ] && ! grep -q '^State:.Z' "/proc/$suite/status" 2>/dev/null; }
while running && [ "$SECONDS" -lt "$limit" ]; do sleep 1; done
if running; then
    wrong "the suite is stuck: $into/stuck.log has what its threads wait for"
    for task in $(pgrep -x memory-test | sed 's|.*|/proc/&/task|'); do
        sudo sh -c 'cd "$1" && for thread in *; do echo "== $thread $(cat "$thread/comm" "$thread/wchan" | paste -sd" ")"; cat "$thread/stack"; done' _ "$task" || true
    done >"$into/stuck.log" 2>&1
    echo w | sudo tee /proc/sysrq-trigger >/dev/null # every blocked task of the machine, into the kernel's log
    kill_suite
    for _ in 1 2 3 4 5 6 7 8 9 10; do ! pgrep -x memory-test >/dev/null || sleep 1; done
fi
if pgrep -x memory-test >/dev/null; then
    status=stuck suite=""
    wrong "it cannot be killed either: restart this machine before the next run"
else
    wait "$suite" || status=$?
    suite=""
fi
echo "ended $(date -u +%FT%TZ), exit $status, load $(cut -d' ' -f1-3 /proc/loadavg)" >>"$into/environment.txt"
"$root/checker/suite_table.py" "$into/suite.log" >"$into/table.tsv"
head -n 1 "$into/table.tsv"

[ "$status" = stuck ] || sudo rmmod virtax_host || wrong "the module cannot be unloaded after the suite: something still holds it"
if [ -e /sys/kernel/debug/kmemleak ] || sudo test -e /sys/kernel/debug/kmemleak; then # not in Ubuntu's own kernel
    for _ in 1 2; do echo scan | sudo tee /sys/kernel/debug/kmemleak >/dev/null; sleep 5; done
    sudo cat /sys/kernel/debug/kmemleak >"$into/kmemleak.log"
    ! grep -q '^unreferenced object' "$into/kmemleak.log" || wrong "the kernel found memory nobody holds: $into/kmemleak.log"
fi
note end
kernel_log
if ! grep -qF "$mark start" "$into/kernel.log" || ! grep -qF "$mark end" "$into/kernel.log"; then
    wrong "the kernel's log of this run is not whole: $into/kernel.log"
fi
if grep -E 'BUG|WARNING:|Oops|KASAN|KCSAN|UBSAN|possible (circular|recursive) locking|blocked for more than|soft lockup|rcu.*(stall|detected)' "$into/kernel.log"; then
    wrong "the kernel's log has the lines above: $into/kernel.log"
fi
check=(--check)
[ -z "$against" ] || check+=(--against "$kept/before.tsv")
"$root/checker/suite_table.py" "$into/suite.log" "${check[@]}" "${filters[@]}" || bad=1
[ "$status" = 0 ] || [ "$status" = 101 ] || wrong "the suite ended with $status, which is no way for it to end"
exit "$bad"
