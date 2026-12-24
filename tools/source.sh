#!/bin/bash
# Fetches virtax at the commit in virtax.version into work/virtax and applies the patches of patches/series, one
# commit each. Run again, it starts from the same clean commit: anything changed by hand in work/virtax is refused,
# not thrown away, unless --force is given.
#
# usage: tools/source.sh [--stock] [--force]
#   --stock   no patches: virtax as it was released
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

stock="" force=""
for word in "$@"; do
    case "$word" in
    --stock) stock=1 ;;
    --force) force=1 ;;
    *) die "usage: tools/source.sh [--stock] [--force]" ;;
    esac
done

mkdir -p "$work"
[ -d "$source_tree/.git" ] || git init --quiet "$source_tree"
cd "$source_tree"
if [ -z "$force" ] && [ -n "$(git status --porcelain)" ]; then
    die "$source_tree has changes that are in no patch: keep them (git diff), or run again with --force"
fi
if ! git cat-file -e "$VIRTAX_COMMIT^{commit}" 2>/dev/null; then
    git fetch --quiet --depth 1 "$VIRTAX_REPOSITORY" "$VIRTAX_COMMIT"
fi
git am --abort 2>/dev/null || true
git checkout --quiet --force --detach "$VIRTAX_COMMIT"
git clean --quiet -fd

count=0
if [ -z "$stock" ]; then
    while read -r patch; do
        git -c user.name=earlyriser -c user.email=earlyriser@localhost am --quiet --keep-cr "$root/patches/$patch" ||
            die "patches/$patch does not apply to virtax $VIRTAX_RELEASE"
        count=$((count + 1))
    done < <(series)
fi
say "virtax $VIRTAX_RELEASE (${VIRTAX_COMMIT:0:12}) with $count patches is in $source_tree"
