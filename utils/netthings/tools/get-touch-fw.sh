#!/bin/bash
# get-touch-fw.sh [gslX680new.ko]: put the touch firmware in the cache
# ($NT_CACHE, default ~/.cache/netthings). build.sh needs it.
# With no file, it pulls the Android touch driver from a factory tablet over
# adb: Android must run, with the tablet's USB on this PC. Do this once, on
# one tablet, before the first install (the install erases Android).
set -euo pipefail
N=$(cd "$(dirname "$0")/.." && pwd)
C=${NT_CACHE:-$HOME/.cache/netthings}
mkdir -p "$C"
ko=${1:-}
if [ -z "$ko" ]; then
	ko=$C/gslX680new.ko
	adb pull /system/vendor/modules/gslX680new.ko "$ko"
fi
python3 "$N/tools/extract-touch-fw.py" "$ko" "$C/gsl1680-netthings.fw"
