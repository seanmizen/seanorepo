#!/bin/bash
# Takes the pictures of our Explorer that measure/compare.py compares with the
# pictures of `capture-explorer.ps1 -Part parity`. It runs on the WSL side and
# uses the test VM. The VM has 1920x1080 while it runs.
# capture-ours.sh OUT PROGRAM
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VM="$HERE/../scripts/test-vm/vm.sh"
OUT="${1:?folder for the pictures}"
PROGRAM="${2:-winlike-explorer}"
tar -C "$HERE/backdrop" --exclude=build -cf - . | "$VM" ssh 'mkdir -p winlike-backdrop && tar -C winlike-backdrop -xmf - && cd winlike-backdrop &&
    cmake -S . -B build -G Ninja > /dev/null && cmake --build build > /dev/null && mkdir -p ~/parity/Alpha'
trap '"$VM" ssh "bash winlike-backdrop/place.sh end; bash winlike-backdrop/place.sh off" > /dev/null 2>&1 || true' EXIT
"$VM" ssh 'sudo python3 vmtools/mouse.py m 1270 20; bash winlike-backdrop/place.sh on'
sleep 2
for colour in white black; do
    for theme in dark light; do
        "$VM" ssh "bash winlike-backdrop/place.sh show $colour $theme $PROGRAM; bash winlike-backdrop/place.sh focus app"
        sleep 1; "$VM" shot "$OUT/ours-$theme-$colour-active.png"
        "$VM" ssh "bash winlike-backdrop/place.sh focus back"
        sleep 1; "$VM" shot "$OUT/ours-$theme-$colour-inactive.png"
        "$VM" ssh 'bash winlike-backdrop/place.sh end'
    done
done
