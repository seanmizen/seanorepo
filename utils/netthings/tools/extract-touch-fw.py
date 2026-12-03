#!/usr/bin/env python3
"""Cut the touch firmware out of the tablet's Android touch driver.

The Silead GSL1680 touch controller needs a firmware table at each power-on.
The repo cannot hold this table (it is the vendor's). The Android driver
(/system/vendor/modules/gslX680new.ko on a factory tablet) holds it as the
symbol GSL1680E_UM732_FW: (u32 address, u32 value) pairs, the same format
that the mainline silead driver reads.

Usage: extract-touch-fw.py gslX680new.ko out.fw
"""

import hashlib
import struct
import sys

SYMBOL = b"GSL1680E_UM732_FW"
# The table from the NetThings PC-5056 tablets.
KNOWN_SHA256 = "96dc11ae50b77b0d"


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    ko = open(sys.argv[1], "rb").read()
    if ko[:4] != b"\x7fELF" or ko[4] != 1 or ko[5] != 1:
        print("extract-touch-fw: the input is not a 32-bit little-endian ELF file", file=sys.stderr)
        return 1
    shoff, = struct.unpack_from("<I", ko, 0x20)
    shentsize, shnum = struct.unpack_from("<HH", ko, 0x2E)
    sections = [struct.unpack_from("<IIIIIIIIII", ko, shoff + i * shentsize) for i in range(shnum)]
    for sh in sections:
        if sh[1] != 2:  # SHT_SYMTAB
            continue
        strtab = sections[sh[6]]
        for off in range(sh[4], sh[4] + sh[5], 16):
            name, value, size, _info, _other, shndx = struct.unpack_from("<IIIBBH", ko, off)
            end = ko.index(b"\0", strtab[4] + name)
            if ko[strtab[4] + name : end] != SYMBOL:
                continue
            start = sections[shndx][4] + value
            fw = ko[start : start + size]
            open(sys.argv[2], "wb").write(fw)
            digest = hashlib.sha256(fw).hexdigest()
            note = "" if digest.startswith(KNOWN_SHA256) else " (this is not the known table: test the touch screen)"
            print(f"extract-touch-fw: {len(fw)} bytes, sha256 {digest[:16]}{note}")
            return 0
    print(f"extract-touch-fw: the symbol {SYMBOL.decode()} is not in the input", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
