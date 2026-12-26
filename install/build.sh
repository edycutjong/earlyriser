#!/bin/bash
# Builds the set that install.sh puts on a worker: virtax at the commit in virtax.version with the patches applied,
# its worker program (which is the storage server too) and its host module, for the kernel this runs on. The module is
# built without virtax's test hooks and says where it came from (modinfo's version and virtax_source). Nothing on the
# server changes but the packages the build needs; everything built is in work/set.
#
# usage: install/build.sh
set -euo pipefail
# shellcheck source=../tools/common.sh
. "$(dirname "$0")/../tools/common.sh"

kernel=$(uname -r)
set_dir=$work/set
# The last step of virtax's release build, link-time optimisation over the whole worker, is the hungry one: its compiler
# reached 8.6 GiB of memory and swap here (results/install/), and with 9 GiB in all it was killed. Said now, not after
# half an hour.
free_kib=$(awk '/^(MemAvailable|SwapFree):/ { sum += $2 } END { print sum }' /proc/meminfo)
[ "$free_kib" -ge $((10 * 1048576)) ] ||
    die "not enough memory to build: $((free_kib / 1048576)) GiB are free in memory and swap, and the build wants 10. Add swap: sudo fallocate -l 8G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile"
"$root/tools/toolchain.sh"
"$root/tools/source.sh"
"$root/tools/programs-toolchain.sh"

export PATH="$HOME/.cargo/bin:$work/zig:$PATH" CARGO_TARGET_DIR=$work/target
export VIRTAX_KERNEL_HEADERS=/lib/modules/$kernel/build
unset VIRTAX_MODULE_TEST_HOOKS
rm -rf "$set_dir"
mkdir -p "$set_dir/module"
cd "$source_tree"

say "building virtax-worker, release profile: a long build the first time"
cargo build --release --locked --package virtax-worker --message-format=json-render-diagnostics >"$set_dir/build.json" ||
    die "virtax-worker did not build"
written=$(sed -n 's/.*"reason":"build-script-executed".*"package_id":"[^"]*worker\/kernel[^"]*".*"out_dir":"\([^"]*\)".*/\1/p' \
    "$set_dir/build.json" | tail -n 1)/module
[ -f "$written/Makefile" ] || die "the build left no source of the module ($written)"

# The module again, from the files virtax counts as its source and a version.h beside them, the way virtax's own
# package does it: the module then says which source it was built from. virtax-install reads that.
worker/kernel/dkms/source "$written" >"$set_dir/source.sha256"
source_sha=$(sha256sum <"$set_dir/source.sha256" | cut -d' ' -f1)
(cd "$written" && cut -c67- "$set_dir/source.sha256" | xargs -d '\n' cp --parents -t "$set_dir/module")
printf '#include <linux/module.h>\nMODULE_VERSION("%s+earlyriser");\nMODULE_INFO(virtax_source, "%s");\n' \
    "$VIRTAX_RELEASE" "$source_sha" >"$set_dir/module/version.h"
make -s -C "$set_dir/module" KERNELDIR="$VIRTAX_KERNEL_HEADERS" VIRTAX_TEST_HOOKS= >"$set_dir/module.log" 2>&1 ||
    { tail -n 30 "$set_dir/module.log" >&2; die "the module did not build"; }

cp "$set_dir/module/virtax_host.ko" "$set_dir/virtax_host.ko"
cp "$CARGO_TARGET_DIR/release/virtax-worker" "$set_dir/virtax-worker"
if modinfo -F parm "$set_dir/virtax_host.ko" | grep -q ':for tests:'; then
    die "the module has virtax's test hooks: not one to install"
fi
{
    echo "release $VIRTAX_RELEASE"
    echo "commit $VIRTAX_COMMIT"
    echo "patches $(git rev-list --count "$VIRTAX_COMMIT..HEAD")"
    echo "kernel $kernel"
    echo "machine $(uname -m)"
    echo "module_source $source_sha"
    echo "module_sha256 $(sha256sum <"$set_dir/virtax_host.ko" | cut -d' ' -f1)"
    echo "worker_sha256 $(sha256sum <"$set_dir/virtax-worker" | cut -d' ' -f1)"
} >"$set_dir/built.txt"
cat "$set_dir/built.txt"
say "the set is in $set_dir"
