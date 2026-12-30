#!/bin/bash
# test-deb.sh: installs, upgrades and removes the packages, and checks each step.
#
# Where: a Debian 13 container that you can discard, as root. Never your own
# computer, because it writes files of an old install into /usr.
#
# Usage: bash test-deb.sh DIR_WITH_DEBS
set -euo pipefail
DIR="$(cd "${1:?usage: test-deb.sh DIR_WITH_DEBS}" && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(id -u)" -eq 0 ] || { echo "test-deb.sh: this needs root" >&2; exit 1; }
[ -n "${CI:-}" ] || [ -f /.dockerenv ] || { echo "test-deb.sh: use a container" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }
install() { apt-get install -y -q --no-install-recommends "$@" > /tmp/apt.log 2>&1 || { tail -30 /tmp/apt.log; fail "apt-get install $*"; }; }
names=(sexplorer winlike-style winlike-taskbar winlike-decoration winlike-icons winlike-pointers)

(cd "$DIR" && sha256sum --quiet -c SHA256SUMS) || fail "checksums"
ok "checksums"

# An older version of each package, with one file that the new one does not have.
old="$(mktemp -d)"
chmod 755 "$old"
for n in "${names[@]}"; do
    dpkg-deb -R "$DIR/$n"_*.deb "$old/$n"
    sed -i 's/^Version: .*/Version: 0.0.1/' "$old/$n/DEBIAN/control"
    mkdir -p "$old/$n/usr/share/$n"
    echo old > "$old/$n/usr/share/$n/only-in-old"
    dpkg-deb --root-owner-group -b "$old/$n" "$old/$n.deb" > /dev/null
done

# What `cmake --install` and the old name of the Explorer leave behind.
echo stray > /usr/bin/sexplorer
echo stray > /usr/bin/winlike-explorer
mkdir -p /usr/share/applications
echo stray > /usr/share/applications/winlike-explorer.desktop

apt-get update -q > /dev/null
install "$old/sexplorer.deb" "$old/winlike-style.deb" "$old/winlike-taskbar.deb" "$old/winlike-decoration.deb" "$old/winlike-icons.deb" "$old/winlike-pointers.deb"
cmp -s /usr/bin/sexplorer <(echo stray) && fail "the package did not replace the file of cmake --install"
ok "install over the files of cmake --install"

install "$DIR"/sexplorer_*.deb "$DIR"/winlike-style_*.deb "$DIR"/winlike-taskbar_*.deb "$DIR"/winlike-decoration_*.deb "$DIR"/winlike-icons_*.deb "$DIR"/winlike-pointers_*.deb
for n in "${names[@]}"; do
    [ "$(dpkg-query -W -f '${Version}' "$n")" = "$(dpkg-deb -f "$DIR/$n"_*.deb Version)" ] || fail "$n has the wrong version"
    [ ! -e "/usr/share/$n/only-in-old" ] || fail "the upgrade left a file of $n"
    [ -z "$(dpkg -V "$n")" ] || fail "$n: a file is different from the package"
done
ok "upgrade"
[ -z "$(find /usr/share/icons/winlike -xtype l)" ] || fail "winlike-icons has a link to nothing"
ok "links of winlike-icons"
# KDE would take the page of music for the speaker, if the theme did not have this link.
[ -n "$(find /usr/share/icons/winlike -lname '*/breeze/status/22/audio-volume-muted.svg')" ] || fail "winlike-icons hides the speaker of Breeze"
ok "icons of Breeze with a name like one of ours"

python3 "$HERE/picture-check.py" /usr/share/icons/winlike && python3 "$HERE/picture-check.py" /usr/share/winlike/icons || fail "a package has a picture that is not ours"
ok "no pictures of Microsoft"
sets="$(HOME="$(mktemp -d)" winlike-icons list 2>&1)" || true
case "$sets" in
    *kde*windows*winlike*) ok "winlike-icons list" ;;
    *kreadconfig6*) ok "winlike-icons tells that kreadconfig6 is missing" ;;
    *) fail "winlike-icons list: $sets" ;;
esac
# KWin reads the SVG files, and X11 programs read the others.
pointers=/usr/share/icons/winlike-pointers
[ -z "$(find "$pointers" -xtype l)" ] || fail "winlike-pointers has a link to nothing"
for name in copy move alias; do
    cmp -s "$pointers/cursors/$name" /usr/share/icons/breeze_cursors/cursors/default || fail "winlike-pointers: $name is not the arrow"
    [ -f "$pointers/cursors_scalable/$name/default.svg" ] || fail "winlike-pointers: $name is not the arrow for KWin"
done
ok "links of winlike-pointers"

HOME="$(mktemp -d)" bash "$HERE/rename-explorer.sh"
[ ! -e /usr/bin/winlike-explorer ] || fail "rename-explorer.sh left the old program"
[ -z "$(dpkg -V sexplorer)" ] || fail "rename-explorer.sh changed a file of the package"
ok "rename-explorer.sh and the package together"

# It must start with only its dependencies. timeout gives 124: it still ran.
code=0
QT_QPA_PLATFORM=offscreen HOME="$(mktemp -d)" XDG_RUNTIME_DIR="$(mktemp -d)" timeout 5 sexplorer /usr 2> /tmp/run.log || code=$?
[ "$code" -eq 124 ] || { cat /tmp/run.log; fail "sexplorer stopped with $code"; }
ok "sexplorer starts"

apt-get remove -y -q "${names[@]}" > /dev/null
for n in "${names[@]}"; do dpkg-deb -c "$DIR/$n"_*.deb | awk '$1 !~ /^d/ { print substr($6, 2) }'; done | while read -r f; do
    [ ! -e "$f" ] || fail "remove left $f"
done
ok "remove"
