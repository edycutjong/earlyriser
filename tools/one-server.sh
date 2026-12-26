#!/bin/bash
# Installs unmodified virtax, the release in virtax.version, on this machine as a single node, the way its documentation
# says (https://docs.virtax.dev/setup/install/one-server). For a machine to lose: virtax has no way to take it away
# again. Needs Ubuntu 26.04 on x86-64, /dev/kvm, and sudo without a password. Every file is checked against the release's sums, and
# those against virtax.version.
#
# usage: tools/one-server.sh [DIRECTORY]      (~/virtax unless given)
# Leaves DIRECTORY/environment: source it, and vx speaks to this node.
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

directory=${1:-$HOME/virtax}
[ "$(uname -m)" = x86_64 ] || die "for x86-64 only"
[ -e /dev/kvm ] || die "no /dev/kvm: virtax can't run a machine here"
sudo -n true || die "this needs sudo without a password"
sudo apt-get update -qq
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends jq openssh-server "linux-headers-$(uname -r)" >/dev/null

mkdir -p "$directory/bin"
cd "$directory"
for file in SHA256SUMS virtax-install-linux-x86_64 vx-linux-x86_64.tar.gz; do
    [ -f "$file" ] || curl -fsSL --retry 3 -o "$file" "$VIRTAX_REPOSITORY/releases/download/v$VIRTAX_RELEASE/$file"
done
echo "$VIRTAX_RELEASE_SUMS  SHA256SUMS" | sha256sum --check --quiet
grep -E ' (virtax-install-linux-x86_64|vx-linux-x86_64.tar.gz)$' SHA256SUMS | sha256sum --check --quiet
install -m 755 virtax-install-linux-x86_64 virtax-install
tar -xzf vx-linux-x86_64.tar.gz -C bin vx

# The installer reaches every node over SSH, this one too: with a key made here, for this machine only.
address=$(ip -4 -j route get 1.1.1.1 | jq -r '.[0].prefsrc') card=$(ip -4 -j route get 1.1.1.1 | jq -r '.[0].dev')
sudo systemctl start ssh
mkdir -p ~/.ssh && chmod 700 ~/.ssh
[ -f ~/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519
grep -qxFf ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys 2>/dev/null || cat ~/.ssh/id_ed25519.pub >>~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
chmod go-w ~ # sshd takes no key from a home folder that others may write to
ssh-keyscan -H "$address" >>~/.ssh/known_hosts 2>/dev/null
ssh -o BatchMode=yes "$(id -un)@$address" true || die "this machine can't reach itself over SSH"

if [ ! -f cluster.toml ]; then
    ./virtax-install init --example single-node </dev/null
    sed -i -e "s/ubuntu@/$(id -un)@/" -e "s/192\.0\.2\.10/$address/g" -e "s/\"eth0\"/\"$card\"/" \
        -e "s/version = \"latest\"/version = \"$VIRTAX_RELEASE\"/" cluster.toml
fi
grep -vE '^ *(#|$)' cluster.toml
# Where Docker is installed it forwards nothing but its own.
if sudo iptables -n -L DOCKER-USER >/dev/null 2>&1; then
    sudo iptables -I DOCKER-USER -s 10.64.0.0/10 -j ACCEPT
    sudo iptables -I DOCKER-USER -d 10.64.0.0/10 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
fi
./virtax-install up cluster.toml </dev/null
# shellcheck disable=SC2016 # the key is read when the file is sourced
printf 'export PATH=%s/bin:$PATH VIRTAX_API=%s VIRTAX_API_KEY="$(cat %s/.virtax-state/api-key)"\n' \
    "$directory" "$address" "$directory" >environment
# shellcheck disable=SC1091
. ./environment
vx version </dev/null
vx node list </dev/null
say "virtax $VIRTAX_RELEASE runs here: . $directory/environment"
