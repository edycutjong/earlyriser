#!/bin/bash
# Installs what building virtax's module and its test program needs, on Ubuntu 24.04 or later: packages, the headers
# of the running kernel, Rust, and the one Zig that virtax's build accepts. Asks for root through sudo.
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

zig_version=0.17.1
rustup_version=1.29.4
case "$(uname -m)" in
x86_64)
    zig_sha256=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a
    rustup_sha256=dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13
    ;;
aarch64)
    zig_sha256=a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795
    rustup_sha256=62688ed6e38d7331725d3d7d6029811188350be85d74f07f6edf22929a8a9125
    ;;
*) die "virtax's module is built for x86-64 and arm64 only, not $(uname -m)" ;;
esac

sudo apt-get update -qq
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends build-essential "linux-headers-$(uname -r)" pkg-config clang lld \
    libclang-dev protobuf-compiler git kmod xz-utils curl ca-certificates libelf-dev python3 >/dev/null

if ! command -v cargo >/dev/null && [ ! -x "$HOME/.cargo/bin/cargo" ]; then
    mkdir -p "$work"
    curl -fsSL --retry 3 -o "$work/rustup-init" \
        "https://static.rust-lang.org/rustup/archive/$rustup_version/$(uname -m)-unknown-linux-gnu/rustup-init"
    echo "$rustup_sha256  $work/rustup-init" | sha256sum --check --quiet
    chmod +x "$work/rustup-init"
    # Which Rust: virtax's rust-toolchain.toml says, and cargo fetches that one when it is first needed.
    "$work/rustup-init" -y --quiet --profile minimal --default-toolchain none >/dev/null
fi
# Each Zig has a directory of its own, so nothing is ever removed to make room for another.
zig=$work/zig-$zig_version
if [ "$("$zig/zig" version 2>/dev/null || true)" != "$zig_version" ]; then
    archive=zig-$(uname -m)-linux-$zig_version.tar.xz
    mkdir -p "$zig"
    curl -fsSL --retry 3 -o "$work/$archive" "https://ziglang.org/download/$zig_version/$archive"
    echo "$zig_sha256  $work/$archive" | sha256sum --check --quiet
    tar -xf "$work/$archive" -C "$zig" --strip-components=1
fi
ln -sfn "$zig" "$work/zig"
say "ready to build for kernel $(uname -r)"
