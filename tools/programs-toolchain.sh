#!/bin/bash
# What building virtax-worker needs beyond the module's toolchain (tools/toolchain.sh): Go, for the part that reads
# container images; the nightly Rust and the bpf-linker that build its eBPF programs; and the Go modules, fetched now
# because the build itself fetches none. The versions are the ones virtax's own ./setup names. After tools/source.sh.
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

bpf_linker_version=0.13.0
case "$(uname -m)" in
x86_64) bpf_linker_sha256=0e9b2b30f68898177f1cb6f0ecbfa909a82479473a49a0ef66529fd088e3e410 ;;
aarch64) bpf_linker_sha256=248e25f5c6a7242b054bd8f705470abb7a5a79b2b7c07df347c5d7049b783452 ;;
*) die "virtax is built for x86-64 and arm64 only, not $(uname -m)" ;;
esac
[ -f "$source_tree/worker/images/go.mod" ] || die "no source yet: run tools/source.sh"
export PATH="$HOME/.cargo/bin:$PATH"

sudo apt-get update -qq
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends golang-go zstd >/dev/null

nightly=$(sed -n 's/^channel = "\(.*\)"$/\1/p' "$source_tree/worker/ebpf/rust-toolchain.toml")
[ -n "$nightly" ] || die "virtax names no toolchain for its eBPF programs"
rustup toolchain install "$nightly" --profile minimal --component rust-src

if [ "$(bpf-linker --version 2>/dev/null || true)" != "bpf-linker $bpf_linker_version" ]; then
    archive=$work/bpf-linker-$bpf_linker_version.tar.zst
    mkdir -p "$work/bin"
    curl -fsSL --retry 3 -o "$archive" \
        "https://github.com/aya-rs/bpf-linker/releases/download/v$bpf_linker_version/bpf-linker-$(uname -m)-unknown-linux-musl.tar.zst"
    echo "$bpf_linker_sha256  $archive" | sha256sum --check --quiet
    tar --zstd -xf "$archive" -C "$work/bin"
    install -m 755 "$work/bin/bpf-linker" "$HOME/.cargo/bin/bpf-linker"
fi

(cd "$source_tree/worker/images" && GOTOOLCHAIN=local GOPRIVATE='github.com/boxd-sh/*' go mod download)
say "ready to build virtax-worker"
