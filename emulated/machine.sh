#!/bin/bash
# A computer without KVM can still run virtax, slowly: this starts an x86-64 Ubuntu machine whose processor, AMD's
# virtualization included, is emulated in software by QEMU, so that there is a /dev/kvm inside it. Good for seeing what
# virtax does. Useless for how fast: no time taken here means anything.
#
# Needs qemu-system-x86_64 (9.0.2 and 11.2.0 were tried; EARLYRISER_QEMU names another one), qemu-img, curl, ssh, 6 GB
# of memory and about 5 GB of disk.
#
# usage: emulated/machine.sh start          make it if it is not there, start it, wait until it answers
#        emulated/machine.sh ssh [COMMAND]  a shell or a command inside
#        emulated/machine.sh stop
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"

image_url=https://cloud-images.ubuntu.com/resolute/20261212/resolute-server-cloudimg-amd64.img
image_sha256=3deac6366b7ab3a2f0c60e96292362ec707ea245c8a5d3cbdff02f5afaa6f1c0
here=$work/emulated
qemu=${EARLYRISER_QEMU:-qemu-system-x86_64}
port=${EARLYRISER_EMULATED_PORT:-22623} # SSH; the machine's port 443 is one further

digest() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
running() { [ -f "$here/pid" ] && kill -0 "$(cat "$here/pid")" 2>/dev/null; }
inside() {
    ssh -i "$here/key" -o IdentitiesOnly=yes -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o ConnectTimeout=5 -o ServerAliveInterval=20 ubuntu@127.0.0.1 "$@"
}

make() {
    mkdir -p "$here/seed"
    if [ ! -f "$here/ubuntu.img" ] || [ "$(digest "$here/ubuntu.img")" != "$image_sha256" ]; then
        curl -fL --retry 3 -o "$here/ubuntu.img" "$image_url"
        [ "$(digest "$here/ubuntu.img")" = "$image_sha256" ] || die "the Ubuntu image is not the one expected"
    fi
    [ -f "$here/key" ] || ssh-keygen -q -t ed25519 -N '' -C earlyriser-emulated -f "$here/key"
    printf 'instance-id: earlyriser\nlocal-hostname: emulated\n' >"$here/seed/meta-data"
    # What would take the package manager or the processor away in the middle of an installation is off.
    cat >"$here/seed/user-data" <<SEED
#cloud-config
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys: ["$(cat "$here/key.pub")"]
bootcmd:
  - systemctl mask --now unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer
  - systemctl mask --now snapd.service snapd.socket snapd.seeded.service
SEED
    qemu-img create -q -f qcow2 -b "$here/ubuntu.img" -F qcow2 "$here/disk.qcow2" 40G
}

start() {
    ! running || { say "it runs already"; answers; return; }
    [ -f "$here/disk.qcow2" ] || make
    # la57 is off: five levels of page tables would only make every nested walk longer.
    "$qemu" -machine q35 -accel tcg,thread=multi,tb-size=1024 -cpu max,la57=off -smp 4 -m 6144 \
        -drive "file=$here/disk.qcow2,if=virtio,format=qcow2,cache=unsafe" \
        -drive "if=virtio,format=raw,readonly=on,file.driver=vvfat,file.dir=$here/seed,file.label=CIDATA" \
        -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$port-:22,hostfwd=tcp:127.0.0.1:$((port + 1))-:443" \
        -display none -serial "file:$here/console.log" -monitor none -daemonize -pidfile "$here/pid"
    say "started; it answers after a minute or two"
    answers
}

answers() {
    for _ in $(seq 120); do
        if inside true 2>/dev/null; then
            inside 'echo "$(uname -srm), $(ls /dev/kvm)"'
            return
        fi
        running || die "QEMU ended: $here/console.log has what the machine said"
        sleep 5
    done
    die "it does not answer after 10 minutes: $here/console.log has what the machine said"
}

stop() {
    running || { say "it is not running"; return; }
    inside 'sudo systemctl poweroff' || true
    for _ in $(seq 150); do running || return 0; sleep 2; done # Ubuntu may give one service two minutes
    die "it still runs after 5 minutes, as process $(cat "$here/pid")"
}

case "${1:-}" in
start | stop) "$1" ;;
ssh) shift; inside "$@" ;;
*) die "usage: emulated/machine.sh start | ssh [COMMAND] | stop" ;;
esac
