#!/bin/bash
# Shows that the checker finds what it looks for: builds the module once for each mistake in planted/, made on purpose,
# and runs the checker on it. Each has to be caught, and caught again from the seed that is printed. The modules are
# made in a source tree of their own and are never installed.
#
# usage: checker/planted.sh [--into DIRECTORY]        (after tools/source.sh)
# shellcheck disable=SC2024 # what root's programs print goes into files of ours, on purpose
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"
export PATH="$HOME/.cargo/bin:$PATH"
into=$work/planted
[ "${1:-}" != --into ] || into=$2
mkdir -p "$into" "$work/planted-tree"
(cd "$root/checker" && CARGO_TARGET_DIR=$work/checker-target cargo build --quiet --release --locked)
checker=$work/checker-target/release/checker
if grep -q '^virtax_host ' /proc/modules; then
    sudo rmmod virtax_host || die "virtax's module is loaded and in use: this is not a machine to test on"
fi

# The same tools and the same commit, in a work directory of their own.
other=$work/planted-tree
ln -sfn "$work/zig" "$other/zig"
rm -rf "$other/virtax"
cp -a "$source_tree" "$other/virtax"

table=$into/table.tsv
printf 'mistake\tcaught by\tseed\tafter\tcaught again from the seed\n' >"$table"
missed=0
attempt() { # log, what to run
    local log=$1 began rc=0
    shift
    began=$(date +%s%N)
    sudo timeout -s KILL 900 "$checker" "$@" >"$log" 2>&1 || rc=$?
    took=$((($(date +%s%N) - began) / 1000000))
    return "$rc"
}
load() {
    for _ in $(seq 60); do ! grep -q '^virtax_host ' /proc/modules || sudo rmmod virtax_host 2>/dev/null || { sleep 1; continue; }; break; done
    sudo insmod "$other/out/virtax_host.ko"
}
for patch in "$root"/checker/planted/*.patch; do
    name=$(basename "$patch" .patch)
    git -C "$other/virtax" checkout --quiet --force
    git -C "$other/virtax" apply "$patch"
    EARLYRISER_WORK=$other "$root/tools/build-module.sh" >"$into/$name.built.txt"
    # The fifth is about layers that are whole: the case made for it. The others by chance alone.
    what=(random --schedules 5000)
    [[ $name != 5-* ]] || what=(shared --loads-only --minutes 5)
    load
    if attempt "$into/$name.log" "${what[@]}" --seed 1; then
        say "$name: NOT CAUGHT"
        printf '%s\t-\t-\t%s ms\t-\n' "$name" "$took" >>"$table"
        missed=$((missed + 1))
        continue
    fi
    seed=$(sed -n 's/.*WRONG in the schedule of seed \([0-9]*\).*/\1/p' "$into/$name.log" | head -n 1)
    how=$(grep -oE 'WRONG BYTES|STUCK|ended with [A-Z][a-z ]+' "$into/$name.log" | head -n 1 || true)
    if [ -z "$seed" ] || [ -z "$how" ]; then
        say "$name: the checker ended without finding it: $into/$name.log"
        missed=$((missed + 1))
        continue
    fi
    after=$took
    [[ $name == 5-* ]] || what=(random --schedules 1 --times 200)
    load
    attempt "$into/$name.again.log" "${what[@]}" --seed "$seed" || true
    # The same finding from the same seed, and not just any end that isn't a success.
    if grep -qE "WRONG in the schedule of seed $seed: .*$how" "$into/$name.again.log"; then
        again="yes, after $took ms"
    else
        again=no missed=$((missed + 1))
    fi
    say "$name: $how, seed $seed, after $after ms; from the seed: $again"
    printf '%s\t%s\t%s\t%s ms\t%s\n' "$name" "$how" "$seed" "$after" "$again" >>"$table"
done
for _ in $(seq 60); do sudo rmmod virtax_host 2>/dev/null && break; sleep 1; done
[ "$missed" = 0 ] || die "$missed of the mistakes were not caught, or not again from their seed"
say "every mistake in planted/ is caught, and again from its seed: $table"
