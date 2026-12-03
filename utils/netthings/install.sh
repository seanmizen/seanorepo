#!/bin/bash
# install.sh: install the netthings image on one tablet (REQ-NETTHINGS-002).
# THIS ERASES ALL OF THE TABLET'S NAND: Android, and all settings.
#
#   utils/netthings/install.sh [--from-ssh HOST] [--key FILE | --no-key] [--yes]
#   utils/netthings/install.sh --watch
#
# The tablet must be on this PC's USB (on WSL: tools/catch-tablet.ps1 must
# run in Windows). This script gets it to FEL in one of these ways:
#   - It is in FEL already (an erased NAND goes to FEL at power-on).
#   - Android runs: "adb reboot efex".
#   - It runs this image: --from-ssh HOST erases its SPL over SSH, then
#     restarts it. With no SPL, the boot ROM goes to FEL.
# Then it loads U-Boot and the install image over FEL. U-Boot erases the
# NAND. Linux writes the system and reports on the USB serial line.
#
# --key FILE  the SSH public key for root on the tablet (default: the first
#             of ~/.ssh/id_ed25519.pub, ~/.ssh/id_rsa.pub). --no-key: none.
# --yes       do not ask before the erase.
# --watch     only wait for the result of an install that runs now (for
#             example, when this script stopped after the FEL load).
# The image is in $NT_OUT (default ~/.cache/netthings/out): run build.sh first.
set -euo pipefail
O=${NT_OUT:-${NT_CACHE:-$HOME/.cache/netthings}/out}
FROM_SSH='' KEY='' NOKEY='' YES='' WATCH=''
while [ $# -gt 0 ]; do
	case $1 in
	--from-ssh) FROM_SSH=$2; shift 2 ;;
	--key) KEY=$2; shift 2 ;;
	--no-key) NOKEY=1; shift ;;
	--yes) YES=1; shift ;;
	--watch) WATCH=1; shift ;;
	*) echo "install.sh: unknown option $1"; exit 2 ;;
	esac
done
say() { echo "install.sh: $(date +%T) $*"; }
die() { echo "install.sh: FAIL: $*" >&2; exit 1; }

W=''
if [ -z "$WATCH" ]; then
for f in uboot/u-boot-sunxi-with-spl.bin uboot/fel-install.scr uboot/mkimage zImage board.dtb initrd-install.uimg; do
	[ -s "$O/$f" ] || die "no $O/$f: run build.sh first"
done
command -v sunxi-fel >/dev/null || die "no sunxi-fel (Debian: apt install sunxi-tools)"
if [ -z "$NOKEY" ] && [ -z "$KEY" ]; then
	for k in ~/.ssh/id_ed25519.pub ~/.ssh/id_rsa.pub; do [ -s "$k" ] && { KEY=$k; break; }; done
	[ -n "$KEY" ] || die "no SSH key in ~/.ssh: give --key FILE or --no-key"
fi

# ---- the install image, with the SSH key ------------------------------------
# Linux reads a second cpio archive after the first one, so the key goes in
# a small archive at the end. The image itself stays generic.
W=$(mktemp -d)
INITRD=$O/initrd-install.uimg
if [ -n "$KEY" ]; then
	mkdir -p "$W/root/install"
	cp "$KEY" "$W/root/install/authorized_keys"
	(cd "$W/root" && find . | cpio -H newc -o --quiet -R 0:0 | gzip -9n) > "$W/key.cpio.gz"
	dd if="$O/initrd-install.uimg" bs=64 skip=1 status=none > "$W/initrd.cpio.gz"
	cat "$W/key.cpio.gz" >> "$W/initrd.cpio.gz"
	"$O/uboot/mkimage" -A arm -O linux -T ramdisk -C gzip -n initrd-install -d "$W/initrd.cpio.gz" "$W/initrd.uimg" >/dev/null
	INITRD=$W/initrd.uimg
	say "SSH key for root: $(cut -d' ' -f3 "$KEY") ($KEY)"
fi

# ---- the tablet to FEL ---------------------------------------------------------
fel() { sunxi-fel ver >/dev/null 2>&1; }
confirm() {
	[ -n "$YES" ] && return 0
	echo "install.sh: this erases ALL of the tablet's NAND: Android and all settings are lost."
	read -r -p "install.sh: type ERASE to go on: " a
	[ "$a" = ERASE ] || die "stopped: nothing changed"
}
if ! fel; then
	if [ -n "$FROM_SSH" ]; then
		confirm; YES=1
		say "erase the SPL on $FROM_SSH and restart it"
		# Do not record the host key: the install gives the tablet a new one.
		ssh -o ConnectTimeout=10 -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
			-o LogLevel=ERROR "root@$FROM_SSH" 'modprobe sunxi_nand 2>/dev/null; sleep 2
			n=$(sed -n "s/^mtd\([0-9]*\): .* \"spl\"\$/\1/p" /proc/mtd)
			[ -n "$n" ] || exit 1
			flash_erase -q /dev/mtd$n 0 0 || exit 1
			sync
			setsid sh -c "sleep 2; reboot -f" </dev/null >/dev/null 2>&1 &' || die "cannot erase the SPL on $FROM_SSH"
	elif command -v adb >/dev/null && [ "$(adb get-state 2>/dev/null)" = device ]; then
		say "Android: adb reboot efex"
		adb reboot efex
	else
		die "the tablet is not in FEL, and Android is not on USB. Use --from-ssh HOST for a tablet that runs this image."
	fi
	say "wait for FEL (1f3a:efe8)"
	for _ in $(seq 1 90); do fel && break; sleep 1; done
fi
fel || die "no FEL device. On WSL, tools/catch-tablet.ps1 must run in Windows."
say "FEL: $(sunxi-fel ver 2>&1)"
confirm

# ---- load and start -------------------------------------------------------------
say "load U-Boot and the install image over FEL ($(($(stat -c %s "$INITRD") / 1048576)) MiB)"
timeout 600 sunxi-fel uboot "$O/uboot/u-boot-sunxi-with-spl.bin" \
	write 0x42000000 "$O/zImage" write 0x43000000 "$O/board.dtb" \
	write 0x43300000 "$INITRD" write 0x43100000 "$O/uboot/fel-install.scr" || die "the FEL load failed"
say "U-Boot erases the NAND, then Linux writes the system (about 5 minutes)"
fi

# ---- the result, from the USB serial line ------------------------------------
# The install Linux's gadget is 0525:a4a7, as /dev/ttyACM*.
acm() {
	for t in /sys/class/tty/ttyACM*; do
		if [ "$(cat "$t/device/../idVendor" 2>/dev/null):$(cat "$t/device/../idProduct" 2>/dev/null)" = 0525:a4a7 ]; then
			echo "/dev/${t##*/}"
		fi
	done | head -n 1
}
result=
end=$((SECONDS + 900))
while [ -z "$result" ] && [ $SECONDS -lt $end ]; do
	tty=$(acm)
	[ -n "$tty" ] || { sleep 2; continue; }
	stty -F "$tty" raw -echo 2>/dev/null || { sleep 2; continue; }
	while IFS= read -r -t 60 line; do
		line=${line%$'\r'}
		case $line in nt-install:*) ;; *) continue ;; esac
		echo "  $line"
		case $line in
		"nt-install: DONE") result=DONE; break ;;
		"nt-install: FAIL "*) result=$line; break ;;
		esac
	done < "$tty" || true
done
if [ -n "$W" ]; then
	rm -f "$W/key.cpio.gz" "$W/initrd.cpio.gz" "$W/initrd.uimg" "$W/root/install/authorized_keys"
	rmdir "$W/root/install" "$W/root" "$W" 2>/dev/null || true
fi
case $result in
DONE)
	say "installed. The tablet restarts from its NAND."
	say "With no Wi-Fi set, it shows the Wi-Fi setup screen. Its name is netthings-<the last 4 digits of its Wi-Fi MAC>."
	;;
"") die "no result in 15 minutes. Look at the tablet's screen (one box for each step)." ;;
*) die "${result#nt-install: }" ;;
esac
