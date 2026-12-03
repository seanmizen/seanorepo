#!/bin/bash
# Runs inside debian:trixie (build.sh starts it). /n = utils/netthings,
# /c = the cache, /o = the output.
# Builds U-Boot v2026.04 for the NAND boot. Output in /o/uboot:
#   u-boot-sunxi-with-spl.bin  U-Boot for FEL (install.sh)
#   u-boot.img                 U-Boot proper for the NAND
#   spl-boot0-blocks0-1.raw    the SPL as boot0: 8 copies, raw page+OOB
#   sunxi-spl.bin              the SPL, for verify-boot0
#   boot.scr, fel-*.scr        the boot scripts
#   verify-boot0.armhf         the boot0 check, for the tablet
#   mkimage                    for this PC (install.sh)
set -euo pipefail
V=v2026.04
apt-get update -qq
apt-get install -y -qq --no-install-recommends build-essential gcc-arm-linux-gnueabihf libc6-dev-armhf-cross \
	bc bison flex libssl-dev libgnutls28-dev python3 python3-dev python3-setuptools \
	python3-pyelftools python3-libfdt swig device-tree-compiler ca-certificates git >/dev/null
git config --global --add safe.directory /c/u-boot
[ -d /c/u-boot/.git ] || git clone -q --depth 1 --branch $V https://source.denx.de/u-boot/u-boot.git /c/u-boot
S=/c/u-boot; O=/o/uboot; B=/c/u-boot-build
git -C $S checkout -q -f $V
export CROSS_COMPILE=arm-linux-gnueabihf- ARCH=arm
cp /n/uboot/netthings_nand_defconfig $S/configs/
cp /n/uboot/sun8i-a23-q8-tablet-u-boot.dtsi $S/arch/arm/dts/
cp /n/uboot/netthings-nand.env $S/board/sunxi/
mkdir -p $B
make -C $S O=$B -s netthings_nand_defconfig
make -C $S O=$B -s -j"$(nproc)" 2>&1 | grep -v "^===\|^$" || true
test -f $B/u-boot-sunxi-with-spl.bin
# Without DM_MTD, U-Boot stops before its console (README.md, known faults).
grep -qx CONFIG_DM_MTD=y $B/.config || { echo "build-uboot: CONFIG_DM_MTD is not set"; exit 1; }
rm -rf $O; mkdir -p $O
cp $B/spl/sunxi-spl.bin $B/spl/sunxi-spl-with-ecc.bin $B/u-boot.img $B/u-boot-sunxi-with-spl.bin $B/tools/mkimage $O/
/n/uboot/tools/mkboot0-8copies.sh $O/sunxi-spl-with-ecc.bin $O/spl-boot0-blocks0-1.raw
# The scripts, without comment lines. U-Boot reads boot.scr as one page.
for t in boot fel-install fel-nandtest fel-nandboot; do
	grep -vE '^[[:space:]]*#' /n/uboot/$t.cmd > /tmp/$t.cmd
	$O/mkimage -A arm -T script -C none -n $t -d /tmp/$t.cmd $O/$t.scr >/dev/null
done
[ "$(stat -c %s $O/boot.scr)" -le 8192 ] || { echo "build-uboot: boot.scr is larger than one page (8 KiB)"; exit 1; }
[ "$(stat -c %s $O/u-boot.img)" -le 2097152 ] || { echo "build-uboot: u-boot.img is larger than one block (2 MiB)"; exit 1; }
# The boot0 check: for this PC, and for the tablet (static armhf).
gcc -O2 -DUSE_HOSTCC -I/n/uboot/tools/stub -o /tmp/verify-boot0 /n/uboot/tools/verify-boot0.c $S/lib/bch.c
arm-linux-gnueabihf-gcc -O2 -static -DUSE_HOSTCC -I/n/uboot/tools/stub -o $O/verify-boot0.armhf /n/uboot/tools/verify-boot0.c $S/lib/bch.c
/tmp/verify-boot0 $O/spl-boot0-blocks0-1.raw $O/sunxi-spl.bin | tail -n 1
echo "build-uboot: SPL $(stat -c %s $O/sunxi-spl.bin) bytes, u-boot.img $(stat -c %s $O/u-boot.img) bytes"
