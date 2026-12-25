#!/bin/bash
# On a kernel built with KASAN and lockdep (tools/debug-kernel.sh makes one): shows that they have
# nothing to say about our change while the checker runs on it, and then that both do speak up about a mistake made on
# purpose, the one for KASAN in the module's Zig.
#
# Lockdep has two things to say about virtax as it was released, without our change, and is off after the first. To
# hear what it says about the rest, this run differs from the module as it ships in two ways:
#   - put-away takes one page's lock in every region that has the page. debug/put-away-nests.patch tells lockdep that
#     only the holder of the module's own lock takes more than one. It changes no code on a kernel without lockdep. In
#     which order that holder takes them is not looked at here, for put-away or for anybody else.
#   - virtax writes to put-away's file, and looks into layers' files, with a page's lock held, while a system
#     call that writes to another file can take that lock in a page fault, itself or by way of a pipe. Lockdep has one
#     class for all files of one kind of file system, so the module's files are on one here that nothing else uses. That hides the order from this run; it doesn't remove
#     it from virtax.
#
# usage: checker/debug-kernel.sh [--into DIRECTORY] [--schedules N] [--minutes M] [--seed S] [--only-planted]
#        (after tools/source.sh, on that kernel)
# shellcheck disable=SC2024 # what root's programs print goes into files of ours, on purpose
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"
into=$work/debug-kernel schedules=1000 minutes=30 seed=1 only=""
while [ $# -gt 0 ]; do
    case "$1" in
    --into) into=$2 ;;
    --schedules) schedules=$2 ;;
    --minutes) minutes=$2 ;;
    --seed) seed=$2 ;;
    --only-planted) only=1; shift; continue ;;
    *) die "usage: checker/debug-kernel.sh [--into DIRECTORY] [--schedules N] [--minutes M] [--seed S] [--only-planted]" ;;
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
    "$root/checker/run" --module "$into/virtax_host.ko" --into "$into" "$@" || die "not silent: $into/$1.log"
    lockdep_on || die "lockdep has switched itself off: see the kernel's log"
}
other=$work/planted-tree
mkdir -p "$other"
ln -sfn "$work/zig" "$other/zig"
rm -rf "$other/virtax"
cp -a "$source_tree" "$other/virtax"
nests=$root/checker/debug/put-away-nests.patch
git -C "$other/virtax" apply "$nests"
EARLYRISER_WORK=$other "$root/tools/build-module.sh" | tee "$into/built.txt"
cp "$other/out/virtax_host.ko" "$into/virtax_host.ko"

files=/var/tmp/earlyriser-checker image=$work/files.img
sudo mkdir -p "$files" "$work/direct"
for old in "$files/direct" "$files"; do ! mountpoint -q "$old" || sudo umount "$old"; done
rm -f "$image"
truncate -s 4G "$image"
mkfs.ext2 -q "$image"
unmount() {
    for old in "$files/direct" "$files"; do ! mountpoint -q "$old" || sudo umount "$old" || true; done
    rm -f "$image"
}
trap unmount EXIT
trap 'exit 130' INT TERM
sudo mount -t ext2 -o loop "$image" "$files"
sudo mkdir "$files/direct"
sudo mount --bind "$work/direct" "$files/direct"

if [ -z "$only" ]; then
    clean late-paths
    clean kill --stuck 300
    clean random --schedules "$schedules" --minutes "$minutes" --seed "$seed" --stuck 300
    clean shared --early --minutes 3 --stuck 300
fi

# Last, because lockdep is off after its report. It is off after one of KASAN's too, so its own comes first.
for what in "1-locks-in-two-orders|possible circular locking dependency" "2-read-after-free|BUG: KASAN: .*(use-after-free|slab-use-after-free)"; do
    name=${what%%|*} report=${what#*|}
    git -C "$other/virtax" checkout --quiet --force
    git -C "$other/virtax" apply "$nests" "$root/checker/planted/debug/$name.patch"
    EARLYRISER_WORK=$other "$root/tools/build-module.sh" >"$into/$name.built.txt"
    since=$(date +%s.%N)
    "$root/checker/run" --module "$other/out/virtax_host.ko" --into "$into/$name" late-paths >"$into/$name.txt" 2>&1 || true
    sudo journalctl --dmesg --since "@$since" --no-hostname -o short-monotonic >"$into/$name.kernel.log"
    grep -qE "$report" "$into/$name.kernel.log" || die "$name was not reported: $into/$name.kernel.log"
    say "$name: reported: $(grep -oE "$report.*" "$into/$name.kernel.log" | head -n 1)"
done
[ -z "$only" ] || { say "a debug kernel ($(uname -r)): both reporters speak up about a planted mistake"; exit 0; }
say "a debug kernel ($(uname -r)): the module is silent over late-paths, kill, $schedules schedules or $minutes minutes, and shared --early; both reporters speak up about a planted mistake"
