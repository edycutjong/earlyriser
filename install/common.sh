# Sourced by install.sh and return.sh: where our files go on a worker, what is asked of it before anything changes,
# and the way back to virtax's own programs and module.
#
# We add files and edit none of virtax's. So going back is taking ours away.
# shellcheck shell=bash disable=SC2034
# shellcheck source=../tools/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/../tools/common.sh"

kernel=$(uname -r)
lib=/usr/local/lib/earlyriser             # our virtax-worker, and what the worker's unit runs before it starts
settings=/etc/earlyriser                  # one word, on or off
state=/var/lib/earlyriser                 # virtax's files as they were, by checksum
modules=/lib/modules/$kernel/earlyriser   # our module; virtax's stays where DKMS put it
depmod_rule=/etc/depmod.d/earlyriser.conf # tells modprobe to take ours, for this kernel
storage_dropin=/etc/systemd/system/virtax-storage.service.d/earlyriser.conf
worker_dropin=/etc/systemd/system/virtax-worker.service.d/earlyriser.conf
stock_program=/usr/local/bin/virtax-worker

installed() { [ -e "$depmod_rule" ] || [ -e "$worker_dropin" ] || [ -e "$storage_dropin" ] || [ -d "$lib" ]; }

# The module DKMS built from virtax's own package, for this kernel.
# (find fails when one of the two folders is missing, which is usual: the answer is what it printed.)
stock_module() { { find "/lib/modules/$kernel/updates" "/lib/modules/$kernel/extra" -name 'virtax_host.ko*' 2>/dev/null || true; } | head -n 1; }

check_server() {
    [ "$(id -u)" = 0 ] || sudo -n true 2>/dev/null || die "this needs root: run it as a user who may sudo without a password"
    local file
    for file in "$stock_program" /etc/systemd/system/virtax-worker.service /etc/systemd/system/virtax-storage.service \
        /etc/virtax/worker.toml; do
        sudo test -f "$file" || die "this is not a virtax worker ($file is missing): install virtax $VIRTAX_RELEASE first, with virtax-install"
    done
    local release stock source expected
    # virtax's installer writes the release on the first line, then the checksum of each file it put there.
    release=$(head -n 1 /var/lib/virtax/installed-server-version-worker 2>/dev/null || true)
    release=${release:-unknown}
    [ "$release" = "$VIRTAX_RELEASE" ] ||
        die "wrong version: this worker runs virtax $release, and these patches are for $VIRTAX_RELEASE and no other"
    stock=$(stock_module)
    [ -n "$stock" ] || die "wrong kernel: virtax's own module is not built for $kernel here (see: dkms status)"
    source=$(modinfo -F virtax_source "$stock")
    expected=MODULE_SOURCE_$(uname -m)
    [ "$source" = "${!expected:-}" ] ||
        die "wrong version: virtax's module here was built from source ${source:-unknown}, not the one our patches change"
}

# "put_away layers regions", by the module's own count. Unloading the module would destroy any of the three.
holds() {
    if [ ! -d /sys/module/virtax_host ]; then
        echo "0 0 0"
        return
    fi
    sudo python3 "$root/tools/held.py" --json |
        python3 -c 'import json, sys; h = json.load(sys.stdin); print(h["put_away"], h["layers"], h["regions"])'
}

refuse_running_machines() {
    local held
    held=$(holds) || die "the module here cannot say what it holds, so it is not unloaded"
    [ "$held" = "0 0 0" ] && return
    read -r put_away layers regions <<<"$held"
    die "running machines: the module holds $regions regions, $layers layers and $put_away bytes put away. Hibernate or stop the machines on this worker (or drain it: vx node drain), then run this again"
}

# Stops the worker and the storage server and unloads the module; on any refusal, starts them again as they were.
take_down() {
    refuse_running_machines
    # The worker first: virtax's unit leaves vmms running over a stop, and no new machine can be made without it.
    sudo systemctl stop virtax-worker.service
    local held
    held=$(holds) || held=unknown
    if [ "$held" != "0 0 0" ]; then
        sudo systemctl start virtax-worker.service
        die "a machine appeared while the worker was stopping (module holds: $held): nothing changed, the worker is started again"
    fi
    # virtax keeps spare vmms ready. With nothing held they are no machine's, and they would keep the module in use.
    sudo systemctl kill --kill-whom=all --signal=SIGTERM virtax-worker.service 2>/dev/null || true
    sudo systemctl stop virtax-storage.service
    local try
    for try in 1 2 3 4 5 6 7 8 9 10; do
        [ ! -d /sys/module/virtax_host ] && return
        sudo rmmod virtax_host 2>/dev/null && return
        sleep 1
    done
    sudo systemctl start virtax-storage.service virtax-worker.service
    die "the module is in use and cannot be unloaded after $try tries: nothing changed, services started again"
}

# The two programs run the file given, and the loaded module is the file given with the interface number given. Both
# services must still be the same processes ten seconds later. Prints what is wrong and returns 1.
verify() { # abi-or-any module-file program
    local abi unit pid before=() after=() bad=0
    abi=$(cat /sys/module/virtax_host/parameters/abi 2>/dev/null || echo none)
    [ "$1" = any ] || [ "$abi" = "$1" ] || { say "the module loaded has interface $abi, not $1"; bad=1; }
    [ "$(cat /sys/module/virtax_host/srcversion 2>/dev/null)" = "$(modinfo -F srcversion "$2")" ] ||
        { say "the module loaded is not $2"; bad=1; }
    [ "$(modinfo -n virtax_host)" = "$2" ] || { say "modprobe would load $(modinfo -n virtax_host), not $2"; bad=1; }
    for unit in virtax-storage virtax-worker; do
        before+=("$(systemctl show -p MainPID --value "$unit.service")")
    done
    sleep 10
    for unit in virtax-storage virtax-worker; do
        pid=$(systemctl show -p MainPID --value "$unit.service")
        after+=("$pid")
        if ! systemctl is-active --quiet "$unit.service" || [ "$pid" = 0 ]; then
            say "$unit is not running: journalctl -u $unit says why"
            bad=1
        elif ! sudo cmp -s "/proc/$pid/exe" "$3"; then
            say "$unit runs another program than $3"
            bad=1
        fi
    done
    [ "${before[*]}" = "${after[*]}" ] || { say "a service was restarted while it was watched: journalctl -u virtax-worker"; bad=1; }
    return "$bad"
}

# virtax's files that exist on this worker and that an installer could touch.
virtax_files() {
    local file
    for file in "$stock_program" /usr/local/bin/virtax-vmm /etc/systemd/system/virtax-storage.service \
        /etc/systemd/system/virtax-worker.service /etc/virtax/worker.toml /etc/virtax/storage.toml \
        /etc/virtax/worker.env "$(stock_module)"; do
        if [ -n "$file" ] && sudo test -f "$file"; then
            echo "$file"
        fi
    done
}

# Takes our files away, starts virtax's own programs on virtax's own module, and checks that it is so.
put_stock_back() {
    take_down
    local stock changed=0
    sudo rm -f "$depmod_rule" "$storage_dropin" "$worker_dropin"
    sudo rmdir "$(dirname "$storage_dropin")" "$(dirname "$worker_dropin")" 2>/dev/null || true
    sudo rm -rf "$lib" "$settings" /run/earlyriser
    # Our module of every kernel: after a change of kernel, the one we were installed on still has it.
    local of
    for of in /lib/modules/*/earlyriser; do
        [ -d "$of" ] || continue
        sudo rm -rf "$of"
        sudo depmod -a "$(basename "$(dirname "$of")")"
    done
    sudo depmod -a "$kernel"
    sudo systemctl daemon-reload
    sudo systemctl reset-failed virtax-storage.service virtax-worker.service 2>/dev/null || true
    sudo systemctl start virtax-storage.service virtax-worker.service || true
    stock=$(stock_module)
    # 2 is the interface of virtax 0.1.21's own module. After an upgrade of virtax it is whatever that release has.
    local abi=2 release
    release=$(head -n 1 /var/lib/virtax/installed-server-version-worker 2>/dev/null || true)
    [ "${release:-$VIRTAX_RELEASE}" = "$VIRTAX_RELEASE" ] || abi=any
    verify "$abi" "$stock" "$stock_program" || die "virtax's own files are in place, but the check above failed"
    if sudo test -f "$state/virtax-files.sha256"; then
        sudo sha256sum --check --quiet "$state/virtax-files.sha256" || changed=1
        if [ "$changed" = 1 ]; then
            say "the files above are not as they were when Early Riser was installed: it edits none, so virtax-install or a hand did"
        else
            say "every virtax file recorded at the install has the same checksum: $(sudo cat "$state/virtax-files.sha256" | wc -l) files"
        fi
        sudo rm -rf "$state"
    fi
    say "stock again: virtax's module (interface $(cat /sys/module/virtax_host/parameters/abi)) and programs, both services running"
}
