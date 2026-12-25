#!/bin/bash
# Builds the host module and virtax's own test program for it, from work/virtax, for the running kernel (or the one
# whose build directory is VIRTAX_KERNEL_HEADERS). Leaves in work/out/: virtax_host.ko with the test hooks virtax's
# suite needs, memory-test, and built.txt, which says what they were made from.
#
# With no module patch applied, the source must be, to the byte, the one virtax's gate passed for this release.
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"

[ -d "$source_tree/worker/kernel" ] || die "no source yet: run tools/source.sh"
export PATH="$work/zig:$HOME/.cargo/bin:$PATH"
export VIRTAX_KERNEL_HEADERS=${VIRTAX_KERNEL_HEADERS:-/lib/modules/$(uname -r)/build}
export VIRTAX_MODULE_TEST_HOOKS=1 CARGO_TARGET_DIR=$work/target

out=$work/out
mkdir -p "$out"
cd "$source_tree"
cargo test --package virtax-host-module --test memory --no-run --message-format=json >"$out/build.json" 2>"$out/build.err" ||
    {
        # KASAN makes every stack frame larger, and virtax's build refuses one above 1,024 bytes, after the module is
        # made. On such a kernel, which is for looking for mistakes and nothing else, that alone is no reason to stop.
        made=$(sed -n 's|.*Error: "\(/.*\)/virtax_host.ko has functions whose stack frame is larger than 1024 bytes: .*|\1|p' "$out/build.err")
        if [ -n "$made" ] && grep -q '^CONFIG_KASAN=y' "$VIRTAX_KERNEL_HEADERS/.config"; then
            cp "$made/virtax_host.ko" "$out/virtax_host.ko"
            rm -f "$out/memory-test"
            {
                echo "virtax $VIRTAX_RELEASE $VIRTAX_COMMIT"
                echo "patches $(git rev-list --count "$VIRTAX_COMMIT..HEAD")"
                echo "module source sha256 $(worker/kernel/dkms/source "$made" | sha256sum | cut -d' ' -f1)"
                echo "kernel $(modinfo -F vermagic "$out/virtax_host.ko" | cut -d' ' -f1) $(uname -m), with KASAN"
                echo "frames above 1,024 bytes, only with KASAN: $(sed -n 's/.*larger than 1024 bytes: \(.*\)"$/\1/p' "$out/build.err")"
            } | tee "$out/built.txt"
            exit 0
        fi
        tail -n 40 "$out/build.err" >&2
        die "the module did not build: $out/build.err has all of it"
    }

directory=$(sed -n 's/.*"reason":"build-script-executed".*"package_id":"[^"]*worker\/kernel[^"]*".*"out_dir":"\([^"]*\)".*/\1/p' "$out/build.json" | tail -n 1)/module
program=$(grep -o '"executable":"[^"]*/memory-[^"]*"' "$out/build.json" | cut -d'"' -f4 | tail -n 1)
[ -f "$directory/virtax_host.ko" ] || die "no module was built ($directory)"
[ -x "$program" ] || die "no test program was built"
cp "$directory/virtax_host.ko" "$out/virtax_host.ko"
cp "$program" "$out/memory-test"

digest=$(worker/kernel/dkms/source "$directory" | sha256sum | cut -d' ' -f1)
expected=MODULE_SOURCE_$(uname -m)
stock=no
if [ "$digest" = "${!expected}" ]; then
    stock=yes
elif git diff --quiet "$VIRTAX_COMMIT" -- worker/kernel; then
    die "worker/kernel is unchanged, but its source is $digest and virtax's gate names ${!expected}"
fi
{
    echo "virtax $VIRTAX_RELEASE $VIRTAX_COMMIT"
    echo "patches $(git rev-list --count "$VIRTAX_COMMIT..HEAD")"
    echo "module source sha256 $digest"
    echo "module source is the release's: $stock"
    echo "kernel $(modinfo -F vermagic "$out/virtax_host.ko" | cut -d' ' -f1) $(uname -m)"
    echo "zig $(zig version)"
    rustc --version
} | tee "$out/built.txt"
