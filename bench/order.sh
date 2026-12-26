#!/bin/bash
# The patched storage server's engine against the real host module, without a virtax machine, in two groups of tests.
# early_module: the order it reads a sleeping machine's memory in. The pool is a file whose reads are slowed, so that there
# is an order to see; the test plays the worker, and its threads touch the memory as processors would.
# late_memory: what a machine's disk does while that memory is late or never comes. Here the test itself lays the late
# pages, or never lays them, and the storage server's disk threads touch them.
#
# Loads the module that tools/build-module.sh left in work/out, runs the tests, unloads it and reads the kernel's log.
# A virtual machine or a server you can lose: a mistake in a kernel module takes the machine down.
#
# usage: bench/order.sh [--into DIRECTORY]
# shellcheck disable=SC2024 # what root's programs print goes into files of ours, on purpose
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"

into=$work/order
[ "${1:-}" != --into ] || into=$2
[ -f "$work/out/virtax_host.ko" ] || die "no module yet: run tools/build-module.sh"
tests=$source_tree/worker/storage/tests/engine
[ -f "$tests/early_module.rs" ] || die "the patches are not applied: $source_tree"
expected=$(cat "$tests/early_module.rs" "$tests/late_memory.rs" | grep -c '^#\[test\]')
if grep -q '^virtax_host ' /proc/modules; then
    sudo rmmod virtax_host || die "virtax's module is loaded and in use: this is not a machine to test on"
fi
mkdir -p "$into" && into=$(cd "$into" && pwd)

export PATH="$HOME/.cargo/bin:$work/zig:$PATH"
cd "$source_tree"
program=$(cargo test --quiet --package virtax-storage --test engine --no-run --message-format=json-render-diagnostics |
    sed -n 's/.*"executable":"\([^"]*\)".*/\1/p' | tail -n 1)
[ -x "$program" ] || die "the tests of the storage server did not build"
{
    cat "$work/out/built.txt"
    echo "running $(uname -r) $(uname -m), $(nproc) processors"
    echo "module sha256 $(sha256sum "$work/out/virtax_host.ko" | cut -d' ' -f1)"
    echo "started $(date -u +%FT%TZ), load $(cut -d' ' -f1-3 /proc/loadavg)"
} >"$into/environment.txt"

mark="earlyriser: order $(date +%s%N)"
echo "$mark start" | sudo tee /dev/kmsg >/dev/null
sudo insmod "$work/out/virtax_host.ko"
trap 'sudo rmmod virtax_host 2>/dev/null || true' EXIT
status=0
(cd worker/storage && sudo timeout --kill-after=10 600 "$program" --ignored --test-threads 1 early_module:: late_memory::) \
    >"$into/tests.log" 2>&1 || status=$?
grep '^test ' "$into/tests.log" || true
bad=0
wrong() { say "$*"; bad=1; }
sleep 1
sudo rmmod virtax_host || wrong "the module cannot be unloaded: something still holds it"
trap - EXIT
echo "$mark end" | sudo tee /dev/kmsg >/dev/null
sudo dmesg | awk -v mark="$mark start" 'index($0, mark) { on = 1 } on' >"$into/kernel.log"
if ! grep -qF "$mark start" "$into/kernel.log" || ! grep -qF "$mark end" "$into/kernel.log"; then
    wrong "the kernel's log of this run is not whole: $into/kernel.log"
fi
if grep -E 'BUG|WARNING:|Oops|KASAN|KCSAN|UBSAN|possible (circular|recursive) locking|blocked for more than|soft lockup' "$into/kernel.log"; then
    wrong "the kernel's log has the lines above: $into/kernel.log"
fi
echo "ended $(date -u +%FT%TZ), exit $status" >>"$into/environment.txt"
passed=$(grep -c '^test .* ok$' "$into/tests.log" || true)
[ "$status" = 0 ] || wrong "the tests ended with $status: $into/tests.log"
[ "$passed" = "$expected" ] || wrong "$passed of $expected tests passed: $into/tests.log"
[ "$bad" = 0 ] || exit 1
say "order: $passed of $expected passed"
