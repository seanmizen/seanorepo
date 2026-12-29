#!/bin/bash
# setup.sh: changes a Debian 13 machine into the winlike desktop.
#
# Where: on the target machine, as your normal user. It uses sudo for the steps
#        that need root. It does not run in WSL.
# When:  on a new machine, and again whenever this file changes. A second run
#        changes nothing.
#
# What it does, in this order:
#   1. KDE Plasma (Wayland), Dolphin, Konsole, Spectacle, Baloo and FSearch
#   2. British locale, dates and keyboard layout
#   3. a backup of the KDE config files, before the first change
#   4. the KDE settings
#   5. the graphical login at start
#
# Usage: bash setup.sh
set -euo pipefail

log() { echo "[winlike] $*"; }
die() { echo "[winlike] ERROR: $*" >&2; exit 1; }
CHANGES=0
changed() { CHANGES=$((CHANGES + 1)); log "  changed: $*"; }

#------------------------------------------------------------------------------
# Checks, before any change
#------------------------------------------------------------------------------
[ "$(id -u)" -ne 0 ] || die "run this as your normal user, not as root"
! grep -qi microsoft /proc/version || die "this is WSL. Use a virtual machine: scripts/test-vm/vm.sh"
# shellcheck source=/dev/null
. /etc/os-release
[ "${ID:-}${VERSION_ID:-}" = debian13 ] || die "this needs Debian 13. This machine has ${PRETTY_NAME:-an unknown system}"
sudo -n true 2> /dev/null || sudo -v || die "sudo is necessary"
HERE="$(cd "$(dirname "$0")" && pwd)"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/winlike"

#------------------------------------------------------------------------------
# 1. Packages
#------------------------------------------------------------------------------
PACKAGES=(
    kde-plasma-desktop kwin-wayland kwin-common sddm plasma-systemmonitor
    dolphin konsole kde-spectacle ark kio-extras ffmpegthumbs
    baloo6 fsearch ripgrep
    fonts-open-sans locales
)
missing=()
for p in "${PACKAGES[@]}"; do
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2> /dev/null)" = installed ] || missing+=("$p")
done
log "Packages: ${#PACKAGES[@]} wanted, ${#missing[@]} missing"
if [ "${#missing[@]}" -gt 0 ]; then
    sudo apt-get update -q
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${missing[@]}"
    changed "installed ${missing[*]}"
fi

#------------------------------------------------------------------------------
# 2. Locale and keyboard
#------------------------------------------------------------------------------
log "Locale and keyboard"
if ! locale -a | grep -qix 'en_GB.utf8'; then
    sudo sed -i 's/^# *en_GB.UTF-8 UTF-8/en_GB.UTF-8 UTF-8/' /etc/locale.gen
    sudo locale-gen
    changed "made the locale en_GB.UTF-8"
fi
if ! grep -qx 'LANG="\?en_GB.UTF-8"\?' /etc/default/locale 2> /dev/null; then
    sudo update-locale LANG=en_GB.UTF-8
    changed "system locale"
fi
if ! grep -qx 'XKBLAYOUT="\?gb"\?' /etc/default/keyboard 2> /dev/null; then
    sudo sed -i 's/^XKBLAYOUT=.*/XKBLAYOUT="gb"/' /etc/default/keyboard
    changed "system keyboard layout"
fi

#------------------------------------------------------------------------------
# 3. Backup, one time only
#------------------------------------------------------------------------------
if [ ! -e "$STATE/backup" ]; then
    mkdir -p "$STATE/backup"
    for f in kdeglobals kwinrc kxkbrc kglobalshortcutsrc baloofilerc dolphinrc plasma-org.kde.plasma.desktop-appletsrc plasmashellrc; do
        [ ! -f "$CONFIG/$f" ] || cp -p "$CONFIG/$f" "$STATE/backup/"
    done
    changed "saved your KDE config files in $STATE/backup"
fi

#------------------------------------------------------------------------------
# 4. KDE settings
#------------------------------------------------------------------------------
# setting FILE GROUP KEY VALUE [TYPE]: writes a value only if it is different.
setting() {
    [ "$(kreadconfig6 --file "$1" --group "$2" --key "$3")" != "$4" ] || return 0
    kwriteconfig6 --file "$1" --group "$2" --key "$3" ${5:+--type "$5"} "$4"
    changed "$1 [$2] $3=$4"
}
log "KDE settings"
setting kxkbrc Layout LayoutList gb
setting kxkbrc Layout Use true bool
setting kdeglobals KDE SingleClick false bool
# Baloo keeps file names only, so search is quick and the index stays small.
setting baloofilerc "Basic Settings" Indexing-Enabled true bool
setting baloofilerc General "only basic indexing" true bool
# Context menus. The user can show the entries again in Dolphin: Configure,
# Context Menu. Compress, Extract (Ark) and Mount stay.
for entry in forgetfileitemaction kactivitymanagerd_fileitem_linking_plugin kdeconnectfileitemaction makefileactions \
    movetonewfolderitemaction plasmavaultfileitemaction sharefileitemaction tagsfileitemaction wallpaperfileitemaction; do
    setting kservicemenurc Show "$entry" false bool
done
# The menu of the desktop background. The user can change it in Desktop and
# Wallpaper, Mouse Actions. Plasma always adds Enter Edit Mode. Group 0 is the desktop, group 1 is the panel.
desktop_menu() {
    local file=plasma-org.kde.plasma.desktop-appletsrc
    local group=(--group ActionPlugins --group 0)
    [ "$1" = plugin ] && set -- 'RightButton;NoModifier' org.kde.contextmenu || group+=(--group 'RightButton;NoModifier')
    [ "$(kreadconfig6 --file "$file" "${group[@]}" --key "$1")" != "$2" ] || return 0
    kwriteconfig6 --file "$file" "${group[@]}" --key "$1" "$2"
    changed "desktop menu: $1=$2"
}
desktop_menu plugin
for entry in _context _open_terminal _display_settings configure; do desktop_menu "$entry" true; done
for entry in _add\ panel _lock_screen _logout _run_command _wallpaper 'add widgets' 'configure shortcuts' \
    'manage activities' remove; do desktop_menu "$entry" false; done
# Our style draws the menus. Without it, Breeze stays.
if ls /usr/lib/*/qt6/plugins/styles/winlike.so > /dev/null 2>&1; then
    setting kdeglobals KDE widgetStyle winlike
fi
# Title bars. The theme is two sets of pictures, one dark and one light. KWin
# cannot change the set when the colours change, so this takes the set for the
# present colour scheme. Run the script again after a change of the scheme.
THEMES="${XDG_DATA_HOME:-$HOME/.local/share}/aurorae/themes"
for theme in winlike-dark winlike-light; do
    diff -rq "$HERE/../decoration/$theme" "$THEMES/$theme" > /dev/null 2>&1 && continue
    mkdir -p "$THEMES/$theme"
    cp "$HERE/../decoration/$theme/"* "$THEMES/$theme/"
    changed "title bar theme $theme"
done
background="$(kreadconfig6 --file kdeglobals --group Colors:Window --key BackgroundNormal --default 239,240,241)"
IFS=, read -r red green blue <<< "$background"
if [ $((red + green + blue)) -lt 384 ]; then theme=winlike-dark; else theme=winlike-light; fi
setting kwinrc org.kde.kdecoration2 library org.kde.kwin.aurorae
setting kwinrc org.kde.kdecoration2 theme "__aurorae__svg__$theme"
# Tiny is the 1 px border of the theme. Larger sizes add more.
setting kwinrc org.kde.kdecoration2 BorderSizeAuto false bool
setting kwinrc org.kde.kdecoration2 BorderSize Tiny
# Left: the icon with the window menu. Right: minimise, maximise, close.
setting kwinrc org.kde.kdecoration2 ButtonsOnLeft M
setting kwinrc org.kde.kdecoration2 ButtonsOnRight IAX
# The Explorer had a different name before.
while read -r line; do changed "$line"; done < <(bash "$HERE/rename-explorer.sh")
# The Start key needs no setting. Plasma opens the launcher with it, and the
# launcher has the focus in its search field.

#------------------------------------------------------------------------------
# 5. Graphical login
#------------------------------------------------------------------------------
if [ "$(systemctl get-default)" != graphical.target ]; then
    sudo systemctl set-default graphical.target
    changed "the machine starts with the graphical login"
fi

if [ "$CHANGES" -eq 0 ]; then
    log "Done. Nothing changed."
else
    log "Done. $CHANGES changes. Restart the computer to use them."
fi
