#!/bin/bash
# build.sh: builds, tests and installs sean's explorer from this source.
#
# Where: Debian 13, as your normal user. It asks for your password for apt.
# It installs a package, thus `sudo apt remove sexplorer` removes all of it.
#
# Usage: bash build.sh          # sexplorer
#        bash build.sh --all    # also the menu style, the taskbar menu, the title bars, the icons and the pointers
set -euo pipefail
SCRIPTS="$(cd "$(dirname "$0")/../scripts" && pwd)"
[ "$(id -u)" -ne 0 ] || { echo "build.sh: run it as your normal user, not as root" >&2; exit 1; }
names=(sexplorer)
[ "${1:-}" != --all ] || names+=(winlike-style winlike-taskbar winlike-decoration winlike-icons winlike-pointers)

sudo bash "$SCRIPTS/build-deb.sh" --install-deps
out="$(mktemp -d)"
trap 'rm -rf -- "$out"' EXIT
chmod 755 "$out" # apt reads the packages as a different user
bash "$SCRIPTS/build-deb.sh" "$out"
files=()
for n in "${names[@]}"; do files+=("$out/$n"_*.deb); done
sudo apt-get install -y --reinstall "${files[@]}"
