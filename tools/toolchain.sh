#!/bin/bash
# Installs what building virtax's module and its test program needs, on Ubuntu 24.04 or later: packages, the headers
# of the running kernel, Rust, and the one Zig that virtax's build accepts. Asks for root through sudo.
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

zig_version=0.17.1
case "$(uname -m)" in
x86_64) zig_sha256=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a ;;
aarch64) zig_sha256=a1546d5646eb184437918d6635ca6b762a0e889eac09cef720ee7a1ed3fe7795 ;;
*) die "virtax's module is built for x86-64 and arm64 only, not $(uname -m)" ;;
esac

export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y -qq --no-install-recommends build-essential "linux-headers-$(uname -r)" pkg-config clang lld \
    libclang-dev protobuf-compiler git kmod xz-utils curl ca-certificates libelf-dev python3 >/dev/null

if ! command -v cargo >/dev/null && [ ! -x "$HOME/.cargo/bin/cargo" ]; then
    curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain none >/dev/null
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
