#!/bin/bash
# Runs inside debian:trixie (build.sh starts it). /n = utils/netthings,
# /c = utils/netthings/.cache.
# Builds Linux 6.12.118 for the tablet: Debian's armmp config, the bootmap
# boot screen, and the patches in kernel/patches. Output: /c/kout/zImage and
# /c/kout/lib/modules/<release>.
set -euo pipefail
V=v6.12.118
apt-get update -qq
apt-get install -y -qq --no-install-recommends gcc-arm-linux-gnueabihf gcc libc6-dev make bc bison flex \
	libssl-dev libelf-dev kmod cpio python3 git ca-certificates xz-utils >/dev/null 2>&1
git config --global --add safe.directory /c/linux
if [ ! -d /c/linux/.git ]; then
	git clone -q --depth 1 --branch $V https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git /c/linux
fi
cd /c/linux
# The tree keeps its objects between builds. A file that changes gets a new
# time stamp, and make builds again what uses it, so change only what is
# different: when each patch is in already, the tree stays as it is.
applied=1
for p in /n/kernel/patches/*.patch; do
	git apply -R --check "$p" 2>/dev/null || applied=
done
if [ -z "$applied" ]; then
	echo "build-kernel: start again from $V and apply the patches"
	git checkout -q -f $V && git clean -q -fd drivers/video
	for p in /n/kernel/patches/*.patch; do
		git apply "$p" || { echo "build-kernel: $p does not apply"; exit 1; }
	done
fi
mkdir -p drivers/video/bootmap
for f in /n/kernel/bootmap/*; do
	cmp -s "$f" "drivers/video/bootmap/${f##*/}" || cp "$f" drivers/video/bootmap/
done
grep -q micron_20nm_pairing_scheme drivers/mtd/nand/raw/nand_micron.c
grep -q use_mdma drivers/mtd/nand/raw/sunxi_nand.c
export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
# An empty LOCALVERSION stops the "+" or "-dirty" from git: the patched
# tree is always "dirty". The release is then always 6.12.118-bootmap.
export LOCALVERSION=
cp /n/kernel/config-armmp /tmp/config
# The bootmap boot screen, the kernel command line additions, and the NAND
# partitions from the device tree.
cat >> /tmp/config <<'CFG'
CONFIG_BOOTMAP=y
CONFIG_FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER=y
CONFIG_LOCALVERSION="-bootmap"
# CONFIG_LOCALVERSION_AUTO is not set
CONFIG_MODULE_SIG_KEY="certs/signing_key.pem"
CONFIG_SYSTEM_TRUSTED_KEYS=""
CONFIG_SYSTEM_REVOCATION_KEYS=""
CONFIG_DEBUG_INFO_NONE=y
CONFIG_CMDLINE="fbcon=map:9 loglevel=1"
CONFIG_CMDLINE_EXTEND=y
CONFIG_MTD_OF_PARTS=y
# CONFIG_CMDLINE_FROM_BOOTLOADER is not set
# CONFIG_DEBUG_INFO_DWARF5 is not set
# CONFIG_DEBUG_INFO_BTF is not set
CFG
# Only a different config makes a new .config (and a full build).
if ! cmp -s /tmp/config .config.nt-input; then
	cp /tmp/config .config && cp /tmp/config .config.nt-input
fi
make -s olddefconfig
for o in BOOTMAP CMDLINE_EXTEND MTD_OF_PARTS; do
	grep -qx "CONFIG_$o=y" .config || { echo "build-kernel: CONFIG_$o is not set"; exit 1; }
done
make -s -j"$(nproc)" zImage modules
rm -rf /c/kout; mkdir -p /c/kout
cp arch/arm/boot/zImage /c/kout/zImage
make -s modules_install INSTALL_MOD_PATH=/c/kout INSTALL_MOD_STRIP=1
make -s kernelrelease > /c/kout/release
echo "build-kernel: built $(cat /c/kout/release)"
