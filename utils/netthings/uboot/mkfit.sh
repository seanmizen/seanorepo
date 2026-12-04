#!/bin/bash
# Make the kernel slot image (FIT) for kernel-a / kernel-b from the same three
# files the SD card uses. The initrd loses its 64-byte uImage header: in a FIT
# it is a plain ramdisk (gzip cpio; the kernel unpacks it).
# Usage: mkfit.sh zImage board.dtb initrd.uimg out.itb [CHIP=FILE.dtb]...
# The FIT has one configuration per NAND chip (REQ-NETTHINGS-008):
# conf-cbada (board.dtb, the default) and one conf-CHIP for each CHIP=FILE.dtb.
# The device trees differ only in the NAND ECC.
# Needs mkimage (out/mkimage from the U-Boot build, or u-boot-tools) and dtc.
set -euo pipefail
z=$(realpath "$1"); d=$(realpath "$2"); i=$(realpath "$3"); o=$4
shift 4
fdts="" confs=""
for e in "cbada=$d" "$@"; do
	c=${e%%=*}; f=$(realpath "${e#*=}")
	fdts="$fdts
		fdt-$c {
			data = /incbin/(\"$f\");
			type = \"flat_dt\"; arch = \"arm\"; compression = \"none\";
			hash { algo = \"crc32\"; };
		};"
	confs="$confs
		conf-$c { kernel = \"kernel\"; fdt = \"fdt-$c\"; ramdisk = \"ramdisk\"; };"
done
MKIMAGE=${MKIMAGE:-$(dirname "$0")/out/mkimage}
t=$(mktemp -d)
dd if="$i" of="$t/initrd" bs=64 skip=1 status=none
cat > "$t/k.its" <<ITS
/dts-v1/;
/ {
	description = "NetThings kernel slot";
	#address-cells = <1>;
	images {
		kernel {
			data = /incbin/("$z");
			type = "kernel"; arch = "arm"; os = "linux"; compression = "none";
			load = <0x42000000>; entry = <0x42000000>;
			hash { algo = "crc32"; };
		};
$fdts
		ramdisk {
			data = /incbin/("$t/initrd");
			type = "ramdisk"; arch = "arm"; os = "linux"; compression = "none";
			hash { algo = "crc32"; };
		};
	};
	configurations {
		default = "conf-cbada";
$confs
	};
};
ITS
"$MKIMAGE" -f "$t/k.its" "$o" >/dev/null
size=$(stat -c %s "$o")
[ "$size" -le $((0x2000000 - 2 * 0x200000)) ] || { echo "$o: $size bytes; the 32 MiB slot needs 2 spare blocks" >&2; exit 1; }
echo "$o: $size bytes"
rm -r "$t"
