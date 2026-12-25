#!/bin/bash
# Fails when the module looks for a page past the one place that knows about late pages (Layer.look): a call of the
# store's own lookups in any file, beyond those listed here with the reason why each is right as it is. A change that
# adds one has to be thought about, and then listed.
#
# usage: checker/lookups.sh        (after tools/source.sh)
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"
zig=$source_tree/worker/kernel/zig
[ -d "$zig" ] || die "no source yet: run tools/source.sh"

# file, function, call, how often. Then why.
listed() {
    cat <<'END'
Away.zig readAway slot 1            the page is known to be put away: is it still in the slot it was read from
Away.zig inRun slot 1               the same, for a run of slots
Away.zig spare get 1                the evictor: which pages in memory were not used lately
Away.zig evict get 1                the evictor: only pages in memory are put away
Layer.zig look look 1               the one place
Layer.zig fromFile get 1            a file's layer is never handed in, so nothing of it is late
Layer.zig fromFile isAbsent 1       the same
Chain.zig find isAbsent 1           the same, asked of a file's layer only
fault.zig resident isAbsent 1       the same
read.zig seen isAbsent 1            the same
read.zig readAways read 1           the page is known to be put away
merge.zig gather get 1              asks the layer being made, not one of the machine's
release.zig releasePage slot 1      asks the machine's own layer only, which is never handed in
storage.zig virtax_storage_page read 1        reading a layer out: only a whole one is opened for it
storage.zig virtax_storage_page isAbsent 1    the same
storage.zig virtax_storage_pages look 1       the same
storage.zig virtax_storage_ready get 1        a hand-in without a list, over which no machine can run
storage.zig virtax_storage_lacks look 1       which declared pages are not here: this asks for exactly that
storage.zig virtax_storage_ready_once look 1  the same
Away.zig evictOne nextPage 1        the evictor: the next page in memory
Away.zig evict hold 1               counts what was put away: no look at a page
control.zig exportLayer writeTo 1   only a whole layer is written out
merge.zig gather next 1             only whole layers are merged: the pages of each
release.zig releasePage take 1      takes a page out of the machine's own layer
runs.zig inStore next 1             HOLDS tells which pages are here now, of a layer still arriving too
storage.zig virtax_storage_declare next 1     whether the layer has any page yet
END
}
found=$(cd "$zig" && awk '
    FNR == 1 { in_function = "-" }
    match($0, /fn [A-Za-z_]+\(/) { in_function = substr($0, RSTART + 3, RLENGTH - 4) }
    /^[ \t]*\/\// { next }
    { line = $0
      while (match(line, /kernel\.store\.(look|get|slot|read|isAbsent|next|nextPage|writeTo|take|hold)\(/)) {
          call = substr(line, RSTART + 13, RLENGTH - 14)
          count[FILENAME " " in_function " " call]++
          line = substr(line, RSTART + RLENGTH) } }
    END { for (key in count) print key, count[key] }' ./*.zig | sed 's#^\./##' | grep -v '^kernel.zig ' | LC_ALL=C sort)
wanted=$(listed | awk '{ print $1, $2, $3, $4 }' | LC_ALL=C sort)
if [ "$found" != "$wanted" ]; then
    diff <(echo "$wanted") <(echo "$found") | grep '^[<>]' | sed 's/^</listed, not there:/; s/^>/there, not listed:/' >&2 || true
    die "somebody looks for pages past Layer.look"
fi
# The store under another name would pass unseen, and so would the C side looking into one by itself.
if grep -nE '(=|return) *kernel\.store *[;,)]|usingnamespace|kernel\.store\.[a-zA-Z]+ *;' "$zig"/*.zig; then
    die "the store has another name in the lines above: call it as kernel.store"
fi
if grep -nE '\b(xa_load|xas_load|xa_find|xas_find|xa_for_each|xas_for_each|xas_next)' "$zig"/../c/*.c | grep -v '/store\.c:'; then
    die "the lines above look into a store outside store.c"
fi
say "lookups: $(echo "$found" | wc -l | tr -d ' ') places ask the store itself, each listed with its reason"
