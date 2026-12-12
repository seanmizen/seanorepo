#!/bin/bash
# Runs inside debian:trixie (build.sh starts it). /n = utils/netthings,
# /c = the cache, /o = the output.
# Inputs: /c/kout (build-kernel.sh), /o/uboot (build-uboot.sh),
# /o/bin/{house-panel,bootmapd-nt,nt-sig,mdnsd-nt}, /c/gsl1680-netthings.fw,
# /n/netthings-update.pub (optional: the update key).
# Optional: /o/image-authorized_keys (build.sh --ssh-keys): SSH keys in the
# image itself. A generic image has none (REQ-NETTHINGS-001).
# Output:
#   /o/zImage /o/board.dtb /o/initrd.uimg  the system, for FEL tests
#   /o/kernel.itb                          the kernel slot image (FIT)
#   /o/initrd-install.uimg                 the system plus /install
set -euo pipefail
dpkg --add-architecture armhf
sed -i 's/Components: main/Components: main non-free-firmware/' /etc/apt/sources.list.d/debian.sources
apt-get update -qq
apt-get install -y -qq --no-install-recommends kmod u-boot-tools cpio xz-utils device-tree-compiler \
	binutils ca-certificates >/dev/null 2>&1
KV=$(cat /c/kout/release)
R=/tmp/root; rm -rf $R; mkdir -p $R/bin $R/sbin $R/etc $R/lib/firmware/rtlwifi $R/lib/firmware/silead $R/lib/modules/$KV

# ---- busybox, the scripts, the programs --------------------------------------
cd /tmp && apt-get download -qq busybox-static:armhf firmware-realtek >/dev/null 2>&1
dpkg-deb -x busybox-static_*.deb /tmp/bb && dpkg-deb -x firmware-realtek_*.deb /tmp/fw
cp /tmp/bb/usr/bin/busybox $R/bin/busybox
for a in sh ash mount umount mkdir cat echo ls sleep grep sort tr setsid modprobe insmod rmmod lsmod dmesg ip ifconfig \
	udhcpc ps kill uname head tail vi wc cut sed awk find dd hexdump free top reboot poweroff mknod chmod ln cp mv rm \
	date watch clear telnetd nc wget route hostname watchdog rmdir sync md5sum stat seq pidof mkfifo cmp \
	df du touch timeout base64 sha256sum hwclock; do
	ln -sf busybox $R/bin/$a
done
ln -sf ../bin/busybox $R/sbin/modprobe; ln -sf ../bin/busybox $R/sbin/insmod; ln -sf ../bin/busybox $R/sbin/udhcpc
cp /n/initramfs/init $R/init && chmod +x $R/init
for f in wifi-apply wifi-forget sensor-net nt-install nt-nand nt-promote nt-bootscr nt-update nt-clock nt-panel; do cp /n/initramfs/$f $R/bin/$f && chmod +x $R/bin/$f; done
cp /n/initramfs/modules-load /n/initramfs/bootmap-times $R/etc/
mkdir -p $R/usr/share/udhcpc && cp /n/initramfs/udhcpc.script $R/usr/share/udhcpc/default.script && chmod +x $R/usr/share/udhcpc/default.script
cp /o/bin/house-panel /o/bin/bootmapd-nt /o/bin/nt-sig /o/bin/mdnsd-nt $R/bin/ && chmod +x $R/bin/house-panel $R/bin/bootmapd-nt $R/bin/nt-sig $R/bin/mdnsd-nt
# The public key of the release key (REQ-NETTHINGS-014). nt-update installs
# only an image with its signature. An image with no key checks no update.
if [ -s /n/netthings-update.pub ]; then
	cp /n/netthings-update.pub $R/etc/netthings-update.pub
	echo "build-initramfs: update key $(cat /n/netthings-update.pub)"
else
	echo "build-initramfs: WARN: no netthings-update.pub: this image checks no update" >&2
fi
# The boot script of this image: nt-bootscr writes it to the NAND
# (REQ-NETTHINGS-006).
cp /o/uboot/boot.scr $R/etc/boot.scr
# The panel's server. The settings (/cfg/panel-url) can change it.
echo https://home.seanmizen.com > $R/etc/panel-url

# ---- firmware: Wi-Fi (Debian) and touch (from the Android driver) -----------
cp /tmp/fw/usr/lib/firmware/rtlwifi/rtl8188eufw.bin $R/lib/firmware/rtlwifi/
cp /c/gsl1680-netthings.fw $R/lib/firmware/silead/gsl1680-netthings.fw

# ---- kernel modules, with their dependencies ---------------------------------
mkdir -p /tmp/k/lib && cp -a /c/kout/lib/modules /tmp/k/lib/
depmod -b /tmp/k "$KV"
for m in $(cat /n/initramfs/modules-load) g_serial sun6i-dma u_serial usb_f_acm usb_f_serial libcomposite u_ether \
	usb_f_ecm usb_f_ncm sunxi_nand ubi ubifs zlib_deflate deflate zstd; do
	modprobe -d /tmp/k -S "$KV" --show-depends "$m" 2>/dev/null | awk '/^insmod/{print $2}'
	modprobe -d /tmp/k -S "$KV" --show-depends "$m" >/dev/null 2>&1 || echo "build-initramfs: WARN: no module $m" >&2
done | sort -u | while read -r f; do
	mkdir -p "$R$(dirname "${f#/tmp/k}")"; cp "$f" "$R${f#/tmp/k}"
done
cp /tmp/k/lib/modules/$KV/modules.{order,builtin,builtin.modinfo} $R/lib/modules/$KV/ 2>/dev/null || true
depmod -b $R "$KV"

# ---- Wi-Fi (wpa_supplicant, iw), SSH (dropbear), NAND (mtd-utils) -----------
# The armhf packages and each library that they need, from the ELF headers.
mkdir -p /tmp/pk && cd /tmp/pk
apt-get install -y -qq --download-only --no-install-recommends wpasupplicant:armhf dropbear-bin:armhf iw:armhf \
	mtd-utils:armhf libc6:armhf >/dev/null 2>&1
for d in /var/cache/apt/archives/*_armhf.deb; do dpkg-deb -x "$d" /tmp/pk/x; done
need() {  # need SRC DST: copy an armhf ELF, and once each, the libraries it needs
	local f=$1 dst=$2 so src
	[ -e "$R$dst" ] && return
	mkdir -p "$(dirname "$R$dst")"; cp -L "$f" "$R$dst"
	for so in $(readelf -d "$f" 2>/dev/null | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p'); do
		src=$(find /tmp/pk/x -name "$so" \( -type f -o -type l \) | head -n 1)
		[ -n "$src" ] || { echo "build-initramfs: no $so for $f"; exit 1; }
		need "$src" "/lib/arm-linux-gnueabihf/$so"
	done
}
need /tmp/pk/x/usr/sbin/wpa_supplicant /sbin/wpa_supplicant
need /tmp/pk/x/usr/sbin/dropbear /sbin/dropbear
need /tmp/pk/x/usr/bin/dropbearkey /bin/dropbearkey
need /tmp/pk/x/usr/sbin/iw /sbin/iw
for t in flash_erase nandwrite nanddump mtdinfo ubiformat ubiattach ubidetach ubimkvol ubinfo ubiupdatevol; do
	need /tmp/pk/x/usr/sbin/$t /sbin/$t
done
need "$(find /tmp/pk/x -name 'ld-linux-armhf.so.3' | head -n 1)" /lib/ld-linux-armhf.so.3
cd /

# ---- accounts, TLS roots, SSH -------------------------------------------------
mkdir -p $R/etc/ssl/certs $R/etc/dropbear $R/root/.ssh
cp /etc/ssl/certs/ca-certificates.crt $R/etc/ssl/certs/
echo 'root:x:0:0:root:/root:/bin/sh' > $R/etc/passwd
echo 'root:x:0:' > $R/etc/group
echo /bin/sh > $R/etc/shells
chmod 700 $R/root/.ssh
if [ -s /o/image-authorized_keys ]; then
	cp /o/image-authorized_keys $R/root/.ssh/authorized_keys && chmod 600 $R/root/.ssh/authorized_keys
	echo "build-initramfs: SSH keys in the image: $(wc -l < /o/image-authorized_keys)"
fi
# A generic image holds no Wi-Fi settings, no token and no host key.
for f in etc/wpa.conf etc/dropbear/dropbear_ed25519_host_key cfg/panel-token; do
	[ ! -e "$R/$f" ] || { echo "build-initramfs: the image must not hold $f"; exit 1; }
done
# "netthings <semver> <build time> kernel <release>". The panel shows the
# semver (REQ-NETTHINGS-007).
VERSION="netthings ${NT_SEMVER:-v0.0.0+dev} $(date -u +%Y-%m-%dT%H:%MZ) kernel $KV"
echo "$VERSION" > $R/etc/netthings-version

# ---- the system image ---------------------------------------------------------
pack() { (cd "$1" && find . | sort | cpio -H newc -o --quiet -R 0:0 | gzip -9n) > "$2"; }
pack $R /tmp/initrd.cpio.gz
mkimage -A arm -O linux -T ramdisk -C gzip -n initrd -d /tmp/initrd.cpio.gz /o/initrd.uimg >/dev/null
cp /c/kout/zImage /o/zImage
# One device tree per NAND chip (REQ-NETTHINGS-008): board.dtb for cbada
# (BCH 40), board-cbaca.dtb (BCH 28). The same values as build-uboot.sh CHIPS.
cat /n/dts/netthings.dts /n/dts/nand.dtsi > /tmp/board.dts
dtc -q -I dts -O dtb -o /o/board.dtb /tmp/board.dts
sed 's/nand-ecc-strength = <40>;/nand-ecc-strength = <28>;/' /tmp/board.dts > /tmp/board-cbaca.dts
grep -q 'nand-ecc-strength = <28>;' /tmp/board-cbaca.dts
dtc -q -I dts -O dtb -o /o/board-cbaca.dtb /tmp/board-cbaca.dts
MKIMAGE=mkimage /n/uboot/mkfit.sh /o/zImage /o/board.dtb /o/initrd.uimg /o/kernel.itb cbaca=/o/board-cbaca.dtb

# ---- the install image: the system plus /install (nt-install) ---------------
mkdir -p $R/install
cp /o/kernel.itb $R/install/
cp /o/uboot/{boot.scr,verify-boot0.armhf} $R/install/
# U-Boot and the SPL for each NAND chip (REQ-NETTHINGS-008): nt-install
# picks the directory for the chip that Linux finds.
for d in /o/uboot/*/; do
	c=$(basename "$d"); mkdir -p $R/install/$c
	cp "$d"{u-boot.img,spl-boot0-blocks0-1.raw,sunxi-spl.bin} $R/install/$c/
done
chmod +x $R/install/verify-boot0.armhf
echo "$VERSION" > $R/install/version
pack $R /tmp/initrd-install.cpio.gz
mkimage -A arm -O linux -T ramdisk -C gzip -n initrd-install -d /tmp/initrd-install.cpio.gz /o/initrd-install.uimg >/dev/null
echo "build-initramfs: $VERSION"
ls -l /o/kernel.itb /o/initrd.uimg /o/initrd-install.uimg
