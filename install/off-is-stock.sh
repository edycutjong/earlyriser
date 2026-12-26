#!/bin/bash
# With early_wake off, which is how it comes, the worker is to wake a machine the way virtax does. This checks what can
# be checked without a server: where the patched worker looks at the setting, and the tests of what is done with it off. In
# the worker's tests the host module and the storage server are fakes; one more test is the storage server's own. No
# machine runs and nothing is timed here: whether a wake with the setting off takes as long as virtax's own has to be measured on a server.
#
# Off is not the same as absent. The module is ours either way, and each time the worker and the storage server connect
# there is one short exchange more, by which the storage server learns that no machine's memory is late. Until then it
# asks before it touches any machine's memory. To have stock again, put virtax's own files back.
#
# usage: install/off-is-stock.sh
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"
[ -f "$source_tree/worker/bin/src/work/coming_in.rs" ] || die "the patches are not applied: $source_tree"
export PATH="$HOME/.cargo/bin:$work/zig:$PATH"
cd "$source_tree"

say "every place in the worker that looks at the setting:"
grep -rnE 'own\.early_wake|self\.early_wake' worker/bin/src --include='*.rs'
looked=$(grep -rhE '\bif self\.early_wake\b' worker/bin/src --include='*.rs' | wc -l)
[ "$looked" = 1 ] || die "$looked places decide by the setting, and this script was written for one: read them"

run() { # package, which of its programs, how many there must be, filter
    local log
    log=$(mktemp)
    cargo test --quiet --package "$1" "$2" -- "$4" >"$log" 2>&1 || { cat "$log"; die "a test failed"; }
    local ok
    ok=$(sed -n 's/^test result: ok\. \([0-9]*\) passed.*/\1/p' "$log" | awk '{ n += $1 } END { print n + 0 }')
    rm "$log"
    [ "$ok" = "$3" ] || die "$ok tests of $1 ran for '$4', and there are $3"
    say "$1, $4: $ok passed"
}
# A wake orders the bring it did before and makes no early region; and a worker that comes back with the setting off still
# looks after what was coming in.
run virtax-worker --bins 2 early_wake_off
# The storage server asks for everybody's memory until it was told whose is late, and then for nobody else's.
run virtax-storage --lib 1 until_the_worker_says
say "with the setting off, a wake brings nothing early and makes no early region (tests with fakes; not timed)"
