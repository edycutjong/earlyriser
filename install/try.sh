#!/bin/bash
# The whole of install/ on a server nobody uses, with a log: what it refuses, the install, the settings, the way back,
# and once more from the start. Each step says what it expects, and the run fails if one does something else.
#
# It needs no machine to run, so it also works where there is no KVM. A running machine is stood in for by one region
# of memory in the module (stand-in.py), a wrong version and a wrong kernel by editing the file that says which they
# are, and putting it back.
#
# usage: EARLYRISER_BENCH_SERVER=yes install/try.sh [LOG]     on a server with virtax installed and no machines
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

[ "${EARLYRISER_BENCH_SERVER:-}" = yes ] ||
    die "this swaps virtax's module and programs several times: set EARLYRISER_BENCH_SERVER=yes on a server nobody uses"
[ $# -le 1 ] || die "usage: install/try.sh [LOG]"
check_server
installed && die "Early Riser is installed here: run install/return.sh first"
[ "$(holds)" = "0 0 0" ] || die "the module holds something: this wants a server with no machines"
set_dir=$work/set
[ -f "$set_dir/built.txt" ] || "$root/install/build.sh"

log=${1:-$work/try.log}
: >"$log"
passed=0 failed=0 region=""
version=/var/lib/virtax/installed-server-version-worker
# Home folders do not belong in a log that is published.
say_both() { printf '%s\n' "$*" | sed "s#$HOME#~#g" | tee -a "$log"; }

# Puts back what a step changed, also when the run is cut off.
cleanup() {
    [ -z "$region" ] || sudo python3 "$root/install/stand-in.py" remove "$region" 2>/dev/null || true
    [ ! -f "$work/version.kept" ] || { sudo cp "$work/version.kept" "$version" && rm -f "$work/version.kept"; }
    [ ! -f "$work/built.kept" ] || mv "$work/built.kept" "$set_dir/built.txt"
}
trap cleanup EXIT

step() { # title, 0 or 1 for the exit expected, text expected in the output, command...
    local title=$1 want=$2 text=$3 out got=0
    shift 3
    say_both ""
    say_both "## $title"
    say_both "\$ ${*//$root\//}"
    out=$("$@" 2>&1) || got=1
    say_both "$out"
    if [ "$got" = "$want" ] && grep -qF -- "$text" <<<"$out"; then
        say_both "as expected"
        passed=$((passed + 1))
    else
        say_both "NOT as expected: wanted exit $want and \"$text\""
        failed=$((failed + 1))
    fi
}

install=$root/install/install.sh
back=$root/install/return.sh
say_both "# $(date -u +%F\ %T) UTC, $(uname -m), kernel $kernel, virtax $VIRTAX_RELEASE"
sed 's/^/set: /' "$set_dir/built.txt" | while read -r line; do say_both "$line"; done

step "the way back on a server that never had it" 0 "nothing of Early Riser is on this server" "$back"

sudo cp "$version" "$work/version.kept"
sudo sed -i '1s/.*/0.1.20/' "$version"
step "another virtax version (the version file says 0.1.20 for this step)" 1 "wrong version" "$install" --early-wake on
sudo cp "$work/version.kept" "$version" && rm -f "$work/version.kept"

cp "$set_dir/built.txt" "$work/built.kept"
sed -i 's/^kernel .*/kernel 0.0.0-another/' "$set_dir/built.txt"
step "another kernel (the set says it was built for another, for this step)" 1 "wrong kernel" "$install" --early-wake on
mv "$work/built.kept" "$set_dir/built.txt"

region=$(sudo python3 "$root/install/stand-in.py" make)
step "a machine running (stood in for)" 1 "running machines" "$install" --early-wake on
sudo python3 "$root/install/stand-in.py" remove "$region" && region=""

step "install, early_wake on" 0 "installed: module interface 3" "$install" --early-wake on
step "the module loaded and the worker's settings" 0 "early_wake = true" \
    sh -c 'echo interface $(cat /sys/module/virtax_host/parameters/abi); modinfo -n virtax_host; sudo grep -n early_wake /run/earlyriser/worker.toml'
step "the module counts what comes in: nothing yet" 0 '"layers": 0' sudo python3 "$root/bench/arriving.py" --json
step "install again without a setting" 1 "already installed" "$install"
step "the setting off, nothing else" 0 "early_wake is off" "$install" --early-wake off
step "another number of background reads" 0 "early_wake is off" "$install" --early-reads 16
step "the storage server's settings" 0 "early_reads = 16" sudo grep -n early_reads /run/earlyriser/storage.toml
step "the setting on again" 0 "early_wake is on" "$install" --early-wake on

sudo cp "$version" "$work/version.kept"
sudo sed -i '1s/.*/0.1.22/' "$version"
step "virtax upgraded under us (the version file says 0.1.22 for this step): the worker does not start" 1 "virtax here is 0.1.22" \
    sudo /usr/local/lib/earlyriser/before-start worker
sudo cp "$work/version.kept" "$version" && rm -f "$work/version.kept"

region=$(sudo python3 "$root/install/stand-in.py" make)
step "the way back with a machine running (stood in for)" 1 "running machines" "$back"
sudo python3 "$root/install/stand-in.py" remove "$region" && region=""

step "the way back" 0 "stock again" "$back"
step "once more: install, off unless asked" 0 "early_wake off" "$install"
step "once more: the way back" 0 "stock again" "$back"

say_both ""
say_both "$passed steps as expected, $failed not"
[ "$failed" = 0 ]
