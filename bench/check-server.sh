#!/bin/bash
# Run first, on the server that will be measured, before any machine is prepared: what every series does between its
# wakes, once each, with no machine. The state is saved and put back, the sides are switched, the caches are dropped and
# checked, and the module is asked. The disk's speed is not measured here: no machine's memory is in the pool yet. It
# needs no KVM, and leaves virtax's own programs and module.
#
# usage: EARLYRISER_BENCH_SERVER=yes bench/check-server.sh
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

[ $# = 0 ] || die "usage: bench/check-server.sh"
server_only
holds_nothing || die "there are machines: this is for before any is made"
saved_state=/var/lib/virtax.saved-check # not the one bench/prepare.sh makes
out=$results/check-server
mkdir -p "$out"
step() { note "$*"; "$@"; }

step save_state
step restore_state
step side stock
step side ours
note "the module's own count: $(arriving "")"
note "brought since a minute ago: $(brought_since "$(date -d '1 minute ago' +'%Y-%m-%d %H:%M:%S')" | wc -l) layers"
step side off
step restore_state
step drop_caches
cold || die "not cold after the caches were dropped"
note "cold"
step side stock
step environment "$out"
sudo rm -rf "$saved_state"
cat "$out/environment.txt"
note "all of it worked"
