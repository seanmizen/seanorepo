#!/bin/bash
# build-deb.sh: builds and tests the Debian packages of winlike.
#
# Where: Debian 13, as a normal user, with the packages of `build-deps` below.
# Output: sexplorer, winlike-style, winlike-taskbar, winlike-decoration, winlike-icons, winlike-pointers and SHA256SUMS in OUT.
#
# The version has the time and the name of the commit, so a later commit
# upgrades an earlier one.
#
# Usage: bash build-deb.sh OUT
#        sudo bash build-deb.sh --install-deps
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

if [ "${1:-}" = --install-deps ]; then
    apt-get update -q
    apt-get install -y -q --no-install-recommends dpkg-dev git ca-certificates
    cd "$ROOT"
    exec apt-get build-dep -y -q --no-install-recommends ./
fi
OUT="${1:?usage: build-deb.sh OUT}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

# A copy, because the build writes beside its source, and changes the version.
WORK="$(mktemp -d)"
trap 'rm -rf -- "$WORK"' EXIT
tar -C "$ROOT" --exclude='build*' --exclude=docs --exclude=measure -cf - debian decoration explorer fonts icons scripts/picture-check.py pointers style taskbar | (mkdir "$WORK/winlike" && tar -C "$WORK/winlike" -xf -)

git_() { git -C "$ROOT" -c safe.directory='*' "$@"; }
if commit="$(git_ rev-parse --short=8 HEAD 2> /dev/null)"; then
    SOURCE_DATE_EPOCH="$(git_ show -s --format=%ct HEAD)"
    export SOURCE_DATE_EPOCH
    stamp="$(date -u -d "@$SOURCE_DATE_EPOCH" +%Y%m%d%H%M%S)"
    sed -i "1s/(\([^)]*\))/(\1+$stamp.$commit)/" "$WORK/winlike/debian/changelog"
fi

export DEB_BUILD_OPTIONS="${DEB_BUILD_OPTIONS:+$DEB_BUILD_OPTIONS }noautodbgsym parallel=${JOBS:-$(nproc)}"
(cd "$WORK/winlike" && dpkg-buildpackage --build=binary --unsigned-changes --unsigned-buildinfo)
cp -- "$WORK"/*.deb "$OUT/"
(cd "$OUT" && sha256sum -- *.deb > SHA256SUMS && cat SHA256SUMS)
