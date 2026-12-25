#!/bin/bash
# Runs the tests that our patches add to virtax's suite (worker/kernel/tests/memory/arriving.rs), the way
# checker/their-tests.sh runs virtax's own, and says how many there were. Everything that script looks at (the module
# goes away again, the kernel says nothing) counts here too.
#
# usage: checker/our-tests.sh [--into DIRECTORY]
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"

into=$work/our-tests
[ "${1:-}" != --into ] || into=$2
expected=$(grep -c '^#\[test\]' "$source_tree/worker/kernel/tests/memory/arriving.rs") || die "the patches are not applied: $source_tree"
"$root/checker/their-tests.sh" --into "$into" arriving::
passed=$(awk -F'\t' '$2 == "ok"' "$into/table.tsv" | wc -l)
[ "$passed" = "$expected" ] || die "$passed of our $expected tests passed: $into/table.tsv"
say "our tests: $passed of $expected passed"
