# Sourced by the scripts in tools/ and checker/: where things are.
# shellcheck shell=bash disable=SC2034
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=${EARLYRISER_WORK:-$root/work}
source_tree=$work/virtax
# shellcheck source=../virtax.version disable=SC1091
. "$root/virtax.version"

say() { printf 'earlyriser: %s\n' "$*"; }
die() { printf 'earlyriser: %s\n' "$*" >&2; exit 1; }

# The patches of the series, one path a line, relative to patches/.
series() { sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$root/patches/series"; }
