#!/bin/bash
# Builds Ubuntu's own kernel source with KASAN and lockdep, with the modules this machine uses now and no others, and
# installs it beside the running kernel. For checker/debug-kernel.sh. About 40 minutes and 6 GB on four processors.
#
# usage: tools/debug-kernel.sh          then restart into the kernel it names
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"
source=linux-source-7.0.0 name=-erdebug
kernel=$work/debug-kernel/$source

sudo apt-get update -qq
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
    "$source" flex bison libssl-dev libelf-dev bc cpio kmod dwarves lbzip2 >/dev/null
mkdir -p "$work/debug-kernel"
[ -d "$kernel" ] || tar -C "$work/debug-kernel" -xf "/usr/src/$source.tar.bz2" ||
    tar -C "$work/debug-kernel" -xf "/usr/src/$source/$source.tar.bz2"
cd "$kernel"
cp "/boot/config-$(uname -r)" .config
lsmod >../lsmod
make -s LSMOD="$PWD/../lsmod" localmodconfig </dev/null
set_() { scripts/config "$@"; }
set_ --set-str SYSTEM_TRUSTED_KEYS "" --set-str SYSTEM_REVOCATION_KEYS "" --set-str LOCALVERSION "$name" -d LOCALVERSION_AUTO
# Not needed here, and long to build; and nothing is signed.
set_ -d DEBUG_INFO_BTF -d DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT -d DEBUG_INFO_DWARF5 -e DEBUG_INFO_NONE -d GDB_SCRIPTS -d RUST \
    -d MODULE_SIG_ALL -d MODULE_SIG -d SECURITY_LOCKDOWN_LSM
set_ -e KASAN -e KASAN_GENERIC -e KASAN_OUTLINE -d KASAN_INLINE -e KASAN_VMALLOC -e KASAN_STACK -d KASAN_HW_TAGS -d KASAN_SW_TAGS
set_ -e PROVE_LOCKING -e PROVE_RCU -e DEBUG_ATOMIC_SLEEP -e DEBUG_LIST -e DEBUG_VM -e DEBUG_PAGEALLOC -e DEBUG_OBJECTS \
    -e DETECT_HUNG_TASK -e KALLSYMS_ALL
make -s olddefconfig
nice -n 10 make -s -j"$(nproc)"
sudo make -s INSTALL_MOD_STRIP=1 modules_install
sudo make -s install
release=$(make -s kernelrelease)
say "kernel $release is installed. Restart into it once with:"
say "  sudo grub-reboot 'Advanced options for Ubuntu>Ubuntu, with Linux $release' && sudo reboot"
