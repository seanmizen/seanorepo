#!/bin/bash
# build.sh: build the netthings tablet image (README.md).
#   utils/netthings/build.sh [--ssh-keys FILE]
# --ssh-keys FILE puts the keys in FILE into the image itself. A generic
# image has no keys: install.sh adds the key of the PC that installs.
# Needs: docker, zig (the version in apps/house/panel/build.zig.zon), and the
# touch firmware in the cache (tools/get-touch-fw.sh makes it).
# The cache (sources, kernel build) is $NT_CACHE, default ~/.cache/netthings.
# The output is $NT_OUT, default $NT_CACHE/out. A second build is fast: the
# kernel and U-Boot trees in the cache build again only what changed.
set -euo pipefail
N=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$N/../.." && pwd)
C=${NT_CACHE:-$HOME/.cache/netthings}
O=${NT_OUT:-$C/out}
KEYS=
while [ $# -gt 0 ]; do
	case $1 in
	--ssh-keys) KEYS=$(realpath "$2"); shift 2 ;;
	*) echo "build.sh: unknown option $1"; exit 2 ;;
	esac
done
mkdir -p "$C" "$O/bin"
[ -s "$C/gsl1680-netthings.fw" ] || {
	echo "build.sh: no touch firmware in $C. Run $N/tools/get-touch-fw.sh (README.md)."
	exit 1
}
rm -f "$O/image-authorized_keys"
[ -z "$KEYS" ] || cp "$KEYS" "$O/image-authorized_keys"

say() { echo "== build.sh: $* ($(date +%T))"; }
# indocker SCRIPT: run SCRIPT in debian:trixie, then give the files back to us.
# The image version, semver from the newest netthings-v* tag
# (REQ-NETTHINGS-007): "v0.1.0" on the tag, "v0.1.0+3" three commits after
# it, "v0.0.0+dev" with no tag. "+dirty" when the tree has changes.
NT_SEMVER=$(git -C "$N" describe --tags --match 'netthings-v*' --dirty=+dirty 2>/dev/null || echo netthings-v0.0.0+dev)
NT_SEMVER=${NT_SEMVER#netthings-}
NT_SEMVER=$(echo "$NT_SEMVER" | sed -E 's/^(v[0-9]+\.[0-9]+\.[0-9]+)-([0-9]+)-g[0-9a-f]+/\1+\2/')
indocker() {
	docker run --rm -e NT_SEMVER="$NT_SEMVER" -v "$N":/n:ro -v "$C":/c -v "$O":/o debian:trixie \
		bash -c "/n/$1; rc=\$?; chown -R $(id -u):$(id -g) /c /o; exit \$rc"
}

say "house-panel, bootmapd-nt and mdnsd-nt (zig, 32-bit ARM)"
(cd "$REPO/apps/house/panel" && zig build -Dtarget=arm-linux-musleabihf -Dcpu=cortex_a7 -Doptimize=ReleaseSmall -p "$O/zig-panel")
cp "$O/zig-panel/bin/house-panel" "$O/bin/"
(cd "$N/bootmapd-nt" && zig build -Dbootmap="$REPO/utils/bootmap" -p "$O/zig-bootmapd")
cp "$O/zig-bootmapd/bin/bootmapd-nt" "$O/bin/"
(cd "$N/mdnsd-nt" && zig build test && zig build -p "$O/zig-mdnsd")
cp "$O/zig-mdnsd/bin/mdnsd-nt" "$O/bin/"
say "nt-sig (zig, 32-bit ARM)"
(cd "$N/nt-sig" && zig build -p "$O/zig-nt-sig")
cp "$O/zig-nt-sig/bin/nt-sig" "$O/bin/"
say "kernel"
indocker kernel/build-kernel.sh
say "U-Boot"
indocker uboot/build-uboot.sh
say "initramfs and kernel.itb"
indocker initramfs/build-initramfs.sh
say "done: $O"
