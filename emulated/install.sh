#!/bin/bash
# Installs unmodified virtax, the release in virtax.version, on the emulated machine as a single node, the way its
# documentation says (https://docs.virtax.dev/setup/install/one-server). Every file is checked against the release's
# sums, and those against virtax.version. About ten minutes.
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"
machine=$root/emulated/machine.sh

"$machine" ssh "RELEASE=$VIRTAX_RELEASE SUMS=$VIRTAX_RELEASE_SUMS REPOSITORY=$VIRTAX_REPOSITORY bash -s" <<'INSIDE'
set -euo pipefail
mkdir -p ~/virtax ~/.local/bin && cd ~/virtax
for file in SHA256SUMS virtax-install-linux-x86_64 vx-linux-x86_64.tar.gz; do
    [ -f "$file" ] || curl -fsSL --retry 3 -o "$file" "$REPOSITORY/releases/download/v$RELEASE/$file"
done
echo "$SUMS  SHA256SUMS" | sha256sum --check --quiet
grep -E ' (virtax-install-linux-x86_64|vx-linux-x86_64.tar.gz)$' SHA256SUMS | sha256sum --check --quiet
install -m 755 virtax-install-linux-x86_64 virtax-install
tar -xzf vx-linux-x86_64.tar.gz -C ~/.local/bin vx
command -v jq >/dev/null || { sudo apt-get update -qq; sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq jq >/dev/null; }

# The installer reaches every node over SSH, this one too.
[ -f ~/.ssh/id_ed25519 ] || { ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519; cat ~/.ssh/id_ed25519.pub >>~/.ssh/authorized_keys; }
address=$(ip -4 -j route get 1.1.1.1 | jq -r '.[0].prefsrc') card=$(ip -4 -j route get 1.1.1.1 | jq -r '.[0].dev')
ssh-keyscan -H "$address" >>~/.ssh/known_hosts 2>/dev/null
if [ ! -f cluster.toml ]; then
    ./virtax-install init --example single-node </dev/null
    sed -i -e "s/192\.0\.2\.10/$address/g" -e "s/\"eth0\"/\"$card\"/" -e "s/version = \"latest\"/version = \"$RELEASE\"/" \
        -e 's/size = "64GiB"/size = "16GiB"/' cluster.toml
fi
./virtax-install up cluster.toml </dev/null
printf 'export PATH=$HOME/.local/bin:$PATH VIRTAX_API=%s VIRTAX_API_KEY="$(cat ~/virtax/.virtax-state/api-key)"\n' "$address" >~/virtax/environment
INSIDE
"$machine" ssh 'cat >virtax/held.py' <"$root/tools/held.py"
"$machine" ssh '. ~/virtax/environment && vx version </dev/null && echo "module source: $(modinfo -F virtax_source virtax_host)"'
