#!/bin/bash
# The way back to virtax as it was: takes away every file install.sh added, loads virtax's own module, starts
# virtax's own programs, and checks all three, and that each virtax file recorded at the install has the same checksum.
# Refuses a worker with machines on it.
#
# usage: install/return.sh
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

[ $# = 0 ] || die "usage: install/return.sh"
[ "$(id -u)" = 0 ] || sudo -n true 2>/dev/null || die "this needs root: run it as a user who may sudo without a password"
if ! installed; then
    say "nothing of Early Riser is on this server"
    exit 0
fi
[ -n "$(stock_module)" ] || die "wrong kernel: virtax's own module is not built for $kernel here (see: dkms status). Build it with: sudo dkms autoinstall"
put_stock_back
