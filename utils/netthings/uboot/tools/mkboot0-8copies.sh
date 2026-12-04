#!/bin/sh
# Lay out 8 copies of a boot0-encoded SPL (sunxi-spl-with-ecc.bin, raw
# page+OOB records) at pages 0, 64, ..., 448: the same places as the factory
# boot0. Output = the first 512 pages as a raw stream of page+OOB records;
# pages without a copy stay 0xff.
# Usage: mkboot0-8copies.sh sunxi-spl-with-ecc.bin out.raw [PAGE+OOB]
# PAGE+OOB: 8936 (8192+744, the default) or 4320 (4096+224).
set -eu
in=$1; out=$2
PG=${3:-8936}
size=$(stat -c %s "$in")
[ $((size % PG)) -eq 0 ] || { echo "input is not whole $PG-byte pages" >&2; exit 1; }
[ $((size / PG)) -le 64 ] || { echo "SPL needs more than 64 pages" >&2; exit 1; }
head -c $((512 * PG)) /dev/zero | tr '\0' '\377' > "$out"
for c in 0 1 2 3 4 5 6 7; do
	dd if="$in" of="$out" bs=$PG seek=$((c * 64)) conv=notrunc status=none
done
