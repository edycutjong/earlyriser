#!/bin/bash
# Shows that the checker finds what it looks for: builds the module once for each mistake in planted/, made on purpose,
# and runs the checker on it. Each has to be caught, and caught again from the seed that is printed. The modules are
# made in a source tree of their own and are never installed.
# As a control the module without a mistake runs over the same seed, and has to come through.
#
# usage: checker/planted.sh [--into DIRECTORY]        (after tools/source.sh and tools/build-module.sh)
# shellcheck disable=SC2024 # what root's programs print goes into files of ours, on purpose
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"
export PATH="$HOME/.cargo/bin:$PATH"
into=$work/planted
[ "${1:-}" != --into ] || into=$2
[ -f "$work/out/virtax_host.ko" ] || die "no module yet: run tools/build-module.sh"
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
printf 'mistake\tcaught by\tseed\tafter\tcaught again from the seed\twithout the mistake\n' >"$table"
missed=0
attempt() { # log, what to run
    local log=$1 began rc=0
    shift
    began=$(date +%s%N)
    sudo timeout -s KILL 900 "$checker" "$@" >"$log" 2>&1 || rc=$?
    took=$((($(date +%s%N) - began) / 1000000))
    return "$rc"
}
load() { # module
    for _ in $(seq 60); do ! grep -q '^virtax_host ' /proc/modules || sudo rmmod virtax_host 2>/dev/null || { sleep 1; continue; }; break; done
    sudo insmod "$1"
}
for patch in "$root"/checker/planted/*.patch; do
    name=$(basename "$patch" .patch)
    git -C "$other/virtax" checkout --quiet --force
    git -C "$other/virtax" apply "$patch"
    EARLYRISER_WORK=$other "$root/tools/build-module.sh" >"$into/$name.built.txt"
    # What each does to a machine: anything else the checker says is about something else.
    case $name in
    3-*) as='STUCK' ;;
    6-*) as='ended with (SIGBUS|Bad address|Input/output error)' ;;
    *) as='WRONG BYTES' ;;
    esac
    # The fifth is about layers that are whole: the case made for it. The others by chance alone.
    what=(random --schedules 5000)
    [[ $name != 5-* ]] || what=(shared --loads-only --minutes 5)
    load "$other/out/virtax_host.ko"
    if attempt "$into/$name.log" "${what[@]}" --seed 1; then
        say "$name: NOT CAUGHT"
        printf '%s\t-\t-\t%s ms\t-\t-\n' "$name" "$took" >>"$table"
        missed=$((missed + 1))
        continue
    fi
    seed=$(sed -n 's/.*WRONG in the schedule of seed \([0-9]*\).*/\1/p' "$into/$name.log" | head -n 1)
    how=$(sed -n '/WRONG in the schedule/p' "$into/$name.log" | grep -oE "$as" | head -n 1 || true)
    if [ -z "$seed" ] || [ -z "$how" ]; then
        say "$name: the checker ended without finding it: $into/$name.log"
        missed=$((missed + 1))
        continue
    fi
    after=$took
    [[ $name == 5-* ]] || what=(random --schedules 1 --times 200)
    load "$other/out/virtax_host.ko"
    attempt "$into/$name.again.log" "${what[@]}" --seed "$seed" || true
    # The same finding from the same seed, and not just any end that isn't a success.
    if grep -qE "WRONG in the schedule of seed $seed: .*$how" "$into/$name.again.log"; then
        again="yes, after $took ms"
    else
        again=no missed=$((missed + 1))
    fi
    [[ $name != 5-* ]] || what=(shared --loads-only --minutes 1)
    load "$work/out/virtax_host.ko"
    if attempt "$into/$name.control.log" "${what[@]}" --seed "$seed"; then
        control="nothing wrong in $took ms"
    else
        control="WRONG as well" missed=$((missed + 1))
    fi
    say "$name: $how, seed $seed, after $after ms; from the seed: $again; without the mistake: $control"
    printf '%s\t%s\t%s\t%s ms\t%s\t%s\n' "$name" "$how" "$seed" "$after" "$again" "$control" >>"$table"
done
for _ in $(seq 60); do sudo rmmod virtax_host 2>/dev/null && break; sleep 1; done
[ "$missed" = 0 ] || die "$missed times a mistake was not caught, or not again from its seed, or the module without it wasn't clean"
say "every mistake in planted/ is caught, and again from its seed, where the module without it is clean: $table"
