#!/bin/bash
# Runs inside debian:trixie (build.sh starts it). /n = utils/netthings,
# /c = the cache, /o = the output.
# Builds U-Boot v2026.04 for the NAND boot, once for each NAND chip
# (REQ-NETTHINGS-008). The SPL has the page geometry built in, and U-Boot
# proper has the ECC in its device tree, so each chip has its own build.
# Output in /o/uboot/<chip>/ (chip = cbada, cbaca; see CHIPS below):
#   u-boot-sunxi-with-spl.bin  U-Boot for FEL (install.sh)
#   u-boot.img                 U-Boot proper for the NAND
#   spl-boot0-blocks0-1.raw    the SPL as boot0: 8 copies, raw page+OOB
#   sunxi-spl.bin              the SPL, for verify-boot0
# and in /o/uboot/, the same for all chips:
#   boot.scr, fel-*.scr        the boot scripts
#   sd-rescue.scr              the SD rescue script (README.md)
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
S=/c/u-boot; O=/o/uboot
git -C $S checkout -q -f $V
export CROSS_COMPILE=arm-linux-gnueabihf- ARCH=arm
# One line per chip: name, page size, OOB size, block size, ECC strength
# (bits per 1024 bytes) for U-Boot proper and Linux. The name is also
# nt_chip in U-Boot's default env (boot.cmd picks the kernel FIT
# configuration with it). Strength = the most that fits the OOB:
# steps x (strength x 14 / 8 + 4) <= OOB.
CHIPS="cbada:0x2000:0x2e8:0x200000:40 cbaca:0x1000:0xe0:0x100000:28"
rm -rf $O; mkdir -p $O
for c in $CHIPS; do
	IFS=: read -r chip page oob block ecc <<<"$c"
	B=/c/u-boot-build-$chip
	sed -e "s/^CONFIG_SYS_NAND_PAGE_SIZE=.*/CONFIG_SYS_NAND_PAGE_SIZE=$page/" \
		-e "s/^CONFIG_SYS_NAND_OOBSIZE=.*/CONFIG_SYS_NAND_OOBSIZE=$oob/" \
		-e "s/^CONFIG_SYS_NAND_BLOCK_SIZE=.*/CONFIG_SYS_NAND_BLOCK_SIZE=$block/" \
		/n/uboot/netthings_nand_defconfig > $S/configs/netthings_nand_defconfig
	sed "s/nand-ecc-strength = <40>;/nand-ecc-strength = <$ecc>;/" \
		/n/uboot/sun8i-a23-q8-tablet-u-boot.dtsi > $S/arch/arm/dts/sun8i-a23-q8-tablet-u-boot.dtsi
	grep -q "nand-ecc-strength = <$ecc>;" $S/arch/arm/dts/sun8i-a23-q8-tablet-u-boot.dtsi
	{ cat /n/uboot/netthings-nand.env; echo "nt_chip=$chip"; } > $S/board/sunxi/netthings-nand.env
	mkdir -p $B
	make -C $S O=$B -s netthings_nand_defconfig
	make -C $S O=$B -s -j"$(nproc)" 2>&1 | grep -v "^===\|^$" || true
	test -f $B/u-boot-sunxi-with-spl.bin
	# Without DM_MTD, U-Boot stops before its console (README.md, known faults).
	grep -qx CONFIG_DM_MTD=y $B/.config || { echo "build-uboot: CONFIG_DM_MTD is not set"; exit 1; }
	grep -qx "CONFIG_SYS_NAND_PAGE_SIZE=$page" $B/.config
	mkdir -p $O/$chip
	cp $B/spl/sunxi-spl.bin $B/spl/sunxi-spl-with-ecc.bin $B/u-boot.img $B/u-boot-sunxi-with-spl.bin $O/$chip/
	/n/uboot/tools/mkboot0-8copies.sh $O/$chip/sunxi-spl-with-ecc.bin $O/$chip/spl-boot0-blocks0-1.raw $((page + oob))
	[ "$(stat -c %s $O/$chip/u-boot.img)" -le $((block)) ] || { echo "build-uboot: $chip: u-boot.img is larger than one block"; exit 1; }
done
cp $B/tools/mkimage $O/
# The scripts, without comment lines. U-Boot reads boot.scr as one page.
for t in boot fel-install fel-nandtest fel-nandboot sd-rescue; do
	grep -vE '^[[:space:]]*#' /n/uboot/$t.cmd > /tmp/$t.cmd
	$O/mkimage -A arm -T script -C none -n $t -d /tmp/$t.cmd $O/$t.scr >/dev/null
done
[ "$(stat -c %s $O/boot.scr)" -le 8192 ] || { echo "build-uboot: boot.scr is larger than one page (8 KiB)"; exit 1; }
# The boot0 check: for this PC, and for the tablet (static armhf).
gcc -O2 -DUSE_HOSTCC -I/n/uboot/tools/stub -o /tmp/verify-boot0 /n/uboot/tools/verify-boot0.c $S/lib/bch.c
arm-linux-gnueabihf-gcc -O2 -static -DUSE_HOSTCC -I/n/uboot/tools/stub -o $O/verify-boot0.armhf /n/uboot/tools/verify-boot0.c $S/lib/bch.c
for c in $CHIPS; do
	IFS=: read -r chip page oob _ _ <<<"$c"
	echo "build-uboot: $chip: $(/tmp/verify-boot0 -p $page -o $oob $O/$chip/spl-boot0-blocks0-1.raw $O/$chip/sunxi-spl.bin | tail -n 1)," \
		"SPL $(stat -c %s $O/$chip/sunxi-spl.bin) bytes, u-boot.img $(stat -c %s $O/$chip/u-boot.img) bytes"
done
