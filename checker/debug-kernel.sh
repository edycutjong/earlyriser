#!/bin/bash
# On a kernel built with KASAN and lockdep (tools/debug-kernel.sh makes one): shows first that both speak up
# about a mistake made on purpose, the one for KASAN in the module's Zig, and then that they have nothing to say about
# the module itself while the checker runs on it. A report of either fails the run.
#
# usage: checker/debug-kernel.sh [--into DIRECTORY] [--schedules N] [--minutes M] [--seed S]
#        (after tools/source.sh and tools/build-module.sh, on that kernel)
# shellcheck disable=SC2024 # what root's programs print goes into files of ours, on purpose
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"
into=$work/debug-kernel schedules=1000 minutes=30 seed=1
while [ $# -gt 0 ]; do
    case "$1" in
    --into) into=$2 ;;
    --schedules) schedules=$2 ;;
    --minutes) minutes=$2 ;;
    --seed) seed=$2 ;;
    *) die "usage: checker/debug-kernel.sh [--into DIRECTORY] [--schedules N] [--minutes M] [--seed S]" ;;
    esac
    shift 2
done
mkdir -p "$into"
config=${VIRTAX_KERNEL_HEADERS:-/lib/modules/$(uname -r)/build}/.config
for option in KASAN KASAN_GENERIC PROVE_LOCKING DEBUG_ATOMIC_SLEEP; do
    grep -q "^CONFIG_$option=y" "$config" || die "this kernel ($(uname -r)) is built without $option"
done
# Lockdep stops for good after its first report, so a kernel that has reported anything can't be trusted to be silent.
lockdep_on() { [ "$(sudo awk '/debug_locks/ { print $2 }' /proc/lockdep_stats)" = 1 ]; }
lockdep_on || die "lockdep has switched itself off since this kernel started: restart the machine first"

clean() {
    say "the module itself, $*"
    "$root/checker/run" --into "$into" "$@" || die "not silent: $into/$1.log"
    lockdep_on || die "lockdep has switched itself off: see the kernel's log"
}
clean late-paths
clean kill --stuck 300
clean random --schedules "$schedules" --minutes "$minutes" --seed "$seed" --stuck 300
clean shared --early --minutes 3 --stuck 300

# Last, because lockdep is off after this.
other=$work/planted-tree
mkdir -p "$other"
ln -sfn "$work/zig" "$other/zig"
rm -rf "$other/virtax"
cp -a "$source_tree" "$other/virtax"
for what in "1-read-after-free|BUG: KASAN: .*(use-after-free|slab-use-after-free)" "2-locks-in-two-orders|possible circular locking dependency"; do
    name=${what%%|*} report=${what#*|}
    git -C "$other/virtax" checkout --quiet --force
    git -C "$other/virtax" apply "$root/checker/planted/debug/$name.patch"
    EARLYRISER_WORK=$other "$root/tools/build-module.sh" >"$into/$name.built.txt"
    since=$(date +%s.%N)
    "$root/checker/run" --module "$other/out/virtax_host.ko" --into "$into/$name" late-paths >"$into/$name.txt" 2>&1 || true
    sudo journalctl --dmesg --since "@$since" --no-hostname -o short-monotonic >"$into/$name.kernel.log"
    grep -qE "$report" "$into/$name.kernel.log" || die "$name was not reported: $into/$name.kernel.log"
    say "$name: reported: $(grep -oE "$report.*" "$into/$name.kernel.log" | head -n 1)"
done
say "a debug kernel ($(uname -r)): the module is silent over late-paths, kill, $schedules schedules or $minutes minutes, and shared --early; both reporters speak up about a planted mistake"
