#!/bin/bash
# Loads the module that tools/build-module.sh left in work/out and runs virtax's own suite for it, one test at a time,
# as virtax's rig does (worker/kernel/try/in-vm). Then unloads the module and reads the kernel's log for anything a
# module must never cause. A virtual machine or a server you can lose: a mistake in a kernel module takes the machine
# down.
#
# usage: checker/their-tests.sh [--into DIRECTORY] [--against TABLE] [FILTER...]
#   --into     where the log, the table and the environment go (work/their-tests unless given)
#   --against  a table of an earlier run: fails only if a test that passed there does not pass here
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
{
    cat "$out/built.txt"
    echo "running $(uname -r) $(uname -m), $(nproc) processors, $(awk '/MemTotal/ { print int($2 / 1024) }' /proc/meminfo) MiB"
    echo "module sha256 $(sha256sum "$out/virtax_host.ko" | cut -d' ' -f1)"
    echo "filters ${filters[*]:-none}"
    echo "started $(date -u +%FT%TZ), load $(cut -d' ' -f1-3 /proc/loadavg)"
} >"$into/environment.txt"

mark="earlyriser: their tests start $(date +%s%N)"
echo "$mark" | sudo tee /dev/kmsg >/dev/null
sudo insmod "$out/virtax_host.ko"
status=0
# shellcheck disable=SC2024 # the log is ours, not root's
sudo env VIRTAX_TRY_QUIET=1 VIRTAX_TRY_DIR=/tmp VIRTAX_TRY_AWAY_DIR="$away" \
    "$out/memory-test" --ignored --nocapture --test-threads 1 "${filters[@]}" >"$into/suite.log" 2>&1 || status=$?
sudo rmmod virtax_host || die "the module cannot be unloaded after the suite: something still holds it"
echo "ended $(date -u +%FT%TZ), exit $status, load $(cut -d' ' -f1-3 /proc/loadavg)" >>"$into/environment.txt"

sudo dmesg | awk -v mark="$mark" 'index($0, mark) { on = 1 } on' >"$into/kernel.log"
"$root/checker/suite_table.py" "$into/suite.log" >"$into/table.tsv"
head -n 1 "$into/table.tsv"

bad=0
if grep -E 'BUG|WARNING:|Oops|KASAN|KCSAN|possible (circular|recursive) locking|blocked for more than|unreferenced object' "$into/kernel.log"; then
    say "the kernel's log has the lines above: $into/kernel.log"
    bad=1
fi
if [ -n "$against" ]; then
    # With a filter, only the tests it lets through are held against the table.
    if [ ${#filters[@]} -gt 0 ]; then
        printf '%s\n' "${filters[@]}" >"$into/filters"
        grep -F -f "$into/filters" "$against" >"$into/against.tsv" || die "no test of $against has ${filters[*]} in its name"
        against=$into/against.tsv
    fi
    "$root/checker/suite_table.py" "$into/suite.log" --against "$against" || bad=1
else
    [ "$status" -eq 0 ] || { awk -F'\t' '$2 != "ok" && !/^#/' "$into/table.tsv"; bad=1; }
fi
exit "$bad"
