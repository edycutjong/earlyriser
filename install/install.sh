#!/bin/bash
# Puts Early Riser on a virtax worker: our module and our virtax-worker beside virtax's own, none of virtax's files
# edited, and a check that both run. Refuses, before anything changes, a worker that is not the virtax version the
# patches are for, a kernel without virtax's module, and a worker with machines on it. If the check fails after the
# swap, virtax's own is put back.
#
# Run it again to change a setting. --early-wake restarts the worker alone, and virtax's unit leaves machines running
# over that. --early-reads also restarts the storage server, which holds the machines' disks: it wants no machines.
#
# usage: install/install.sh [--early-wake on|off] [--early-reads N]
#   --early-wake    off unless given: then a wake is as in virtax
#   --early-reads   how many reads of memory nobody waits for are on their way while somebody waits (8 unless given)
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

early="" reads=""
while [ $# -gt 0 ]; do
    case "$1" in
    --early-wake)
        early=${2:-}
        [ "$early" = on ] || [ "$early" = off ] || die "--early-wake takes on or off"
        shift 2
        ;;
    --early-reads)
        reads=${2:-}
        # no leading zero: the storage server's settings file would not read with one
        [[ "$reads" =~ ^(0|[1-9][0-9]{0,3})$ ]] || die "--early-reads takes a number up to 9999"
        shift 2
        ;;
    *) die "usage: install/install.sh [--early-wake on|off] [--early-reads N]" ;;
    esac
done

check_server
set_dir=$work/set

# Ours already, for this kernel, and no other set has been built since: only the setting can change.
ours_is_running() {
    [ -f "$lib/built.txt" ] && grep -qx "commit $VIRTAX_COMMIT" "$lib/built.txt" &&
        grep -qx "kernel $kernel" "$lib/built.txt" && [ "$(cat /sys/module/virtax_host/parameters/abi 2>/dev/null)" = 3 ] &&
        { [ ! -f "$set_dir/built.txt" ] || cmp -s "$set_dir/built.txt" "$lib/built.txt"; }
}
if ours_is_running; then
    [ -n "$early$reads" ] ||
        die "already installed, early_wake is $(cat "$settings/early_wake"). To change a setting: --early-wake on|off, --early-reads N"
    if [ -n "$early" ]; then
        echo "$early" | sudo tee "$settings/early_wake" >/dev/null
    fi
    if [ -n "$reads" ]; then
        refuse_running_machines
        echo "$reads" | sudo tee "$settings/early_reads" >/dev/null
        sudo systemctl restart virtax-storage.service
    fi
    sudo systemctl restart virtax-worker.service
    verify 3 "$modules/virtax_host.ko" "$lib/virtax-worker" || die "a service did not come back: see above"
    say "early_wake is $(cat "$settings/early_wake")"
    exit 0
fi
installed && die "another set is installed, or its kernel has changed: run install/return.sh first"

[ -f "$set_dir/built.txt" ] || "$root/install/build.sh"
built() { sed -n "s/^$1 //p" "$set_dir/built.txt"; }
[ "$(built commit)" = "$VIRTAX_COMMIT" ] || die "the set in $set_dir is for another virtax commit: run install/build.sh"
[ "$(built kernel)" = "$kernel" ] ||
    die "wrong kernel: the set in $set_dir was built for $(built kernel), and this server runs $kernel: run install/build.sh"
[ "$(built module_sha256)" = "$(sha256sum <"$set_dir/virtax_host.ko" | cut -d' ' -f1)" ] &&
    [ "$(built worker_sha256)" = "$(sha256sum <"$set_dir/virtax-worker" | cut -d' ' -f1)" ] ||
    die "the set in $set_dir is not what its built.txt says: run install/build.sh"
refuse_running_machines

# The units' own start lines, with our program in place of virtax's and, for the worker, the settings file that
# before-start writes. Made now, so that a unit that is not as expected stops us before anything changes.
start_line() { # unit
    local line
    [ "$(systemctl cat "$1" | grep -c '^ExecStart=.')" = 1 ] || die "$1 has more than one start line: not a unit we know"
    line=$(systemctl cat "$1" | grep '^ExecStart=.')
    case "$line" in
    "ExecStart=$stock_program "*) echo "ExecStart=$lib/virtax-worker ${line#"ExecStart=$stock_program "}" ;;
    *) die "$1 does not start $stock_program" ;;
    esac
}
storage_line=$(start_line virtax-storage.service)
worker_line=$(start_line virtax-worker.service)
case "$worker_line" in
*" --config /etc/virtax/worker.toml "*) ;;
*) die "virtax-worker.service does not read /etc/virtax/worker.toml" ;;
esac
worker_line=${worker_line/ --config \/etc\/virtax\/worker.toml / --config \/run\/earlyriser\/worker.toml }
case "$storage_line" in
*" --config /etc/virtax/storage.toml "*) ;;
*) die "virtax-storage.service does not read /etc/virtax/storage.toml" ;;
esac
storage_line=${storage_line/ --config \/etc\/virtax\/storage.toml / --config \/run\/earlyriser\/storage.toml }

# Nothing is written before the services are down and the module unloaded: a refusal up to here leaves no trace.
take_down
# From here a failure leaves a worker with no virtax running on it, so it puts virtax's own back.
undo() {
    trap - ERR
    say "the install failed: putting virtax's own back"
    put_stock_back
    exit 1
}
trap undo ERR
sudo mkdir -p "$lib" "$settings" "$state" "$modules" "$(dirname "$storage_dropin")" "$(dirname "$worker_dropin")"
virtax_files | xargs -d '\n' sudo sha256sum | sudo tee "$state/virtax-files.sha256" >/dev/null
sudo install -m 755 "$set_dir/virtax-worker" "$lib/virtax-worker"
sudo install -m 755 "$root/install/before-start" "$lib/before-start"
sudo install -m 644 "$set_dir/built.txt" "$lib/built.txt"
echo "${early:-off}" | sudo tee "$settings/early_wake" >/dev/null
if [ -n "$reads" ]; then
    echo "$reads" | sudo tee "$settings/early_reads" >/dev/null
fi
sudo install -m 644 "$set_dir/virtax_host.ko" "$modules/virtax_host.ko"
echo "override virtax_host $kernel earlyriser" | sudo tee "$depmod_rule" >/dev/null
printf '# Early Riser. install/return.sh takes this file away.\n[Service]\nExecStartPre=%s storage\nExecStart=\n%s\n' \
    "$lib/before-start" "$storage_line" | sudo tee "$storage_dropin" >/dev/null
printf '# Early Riser. install/return.sh takes this file away.\n[Service]\nExecStartPre=%s worker\nExecStart=\n%s\n' \
    "$lib/before-start" "$worker_line" | sudo tee "$worker_dropin" >/dev/null
sudo depmod -a "$kernel"
sudo systemctl daemon-reload
sudo systemctl start virtax-storage.service virtax-worker.service
verify 3 "$modules/virtax_host.ko" "$lib/virtax-worker" || undo
trap - ERR

say "installed: module interface 3, virtax-worker from $lib, early_wake ${early:-off}"
say "check from where vx runs: vx node list. It names this worker as built differently from the control node: it is."
say "go back with install/return.sh, and run that before any virtax-install up"
