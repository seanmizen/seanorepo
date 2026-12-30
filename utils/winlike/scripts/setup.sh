#!/bin/bash
# setup.sh: changes a Debian 13 machine into the winlike desktop.
#
# Where: on the target machine, as your normal user. It uses sudo for the steps
#        that need root. It does not run in WSL.
# When:  on a new machine, and again whenever this file changes. A second run
#        changes nothing.
#
# What it does, in this order:
#   1. KDE Plasma (Wayland), Dolphin, Ghostty, FeatherPad, Spectacle, Baloo and FSearch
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
    dolphin kde-spectacle ark kio-extras ffmpegthumbs kdegraphics-thumbnailers
    baloo6 fsearch ripgrep featherpad
    fonts-open-sans breeze-cursor-theme locales wget network-manager plasma-nm
)
missing=()
for p in "${PACKAGES[@]}"; do
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2> /dev/null)" = installed ] || missing+=("$p")
done
log "Packages: ${#PACKAGES[@]} wanted, ${#missing[@]} missing"
if [ "${#missing[@]}" -gt 0 ]; then
    sudo apt-get update -q
    # "konsole-" keeps Konsole out. The desktop recommends it, and KWrite.
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${missing[@]}" konsole- kwrite- kate-
    changed "installed ${missing[*]}"
fi

# Ghostty, the only terminal program. Debian 13 does not have it, so this takes
# the package that ghostty.org names. To update: change the version and both sums.
GHOSTTY=1.4.0-0~ppa2
if [ "$(dpkg-query -W -f='${db:Status-Status} ${Version}' ghostty 2> /dev/null)" != "installed $GHOSTTY" ]; then
    arch="$(dpkg --print-architecture)"
    case "$arch" in
        amd64) sum=82cae2f554a6a666ac9a79095f32d1e9f100a000aa4ba5d45cfea22e1e16c2b6 ;;
        arm64) sum=ceaf126fb1714427e910dddb2a5bc4062128415092da7b0a50cd7610d04e8ec3 ;;
        *) die "there is no Ghostty package for $arch" ;;
    esac
    tmp="$(mktemp -d)"
    deb="$tmp/ghostty.deb"
    wget -q -O "$deb" "https://github.com/mkasberg/ghostty-ubuntu/releases/download/${GHOSTTY//\~/-}/ghostty_${GHOSTTY/\~/.}_${arch}_trixie.deb" ||
        die "cannot download Ghostty $GHOSTTY"
    echo "$sum  $deb" | sha256sum --check --quiet || die "the Ghostty package has a wrong checksum"
    chmod 755 "$tmp" # apt reads the file as a different user
    sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "$deb"
    rm -- "$deb"
    rmdir -- "$tmp"
    changed "installed ghostty $GHOSTTY"
fi
# Ghostty and FeatherPad replace these.
for p in konsole kwrite kate kate-data; do
    [ "$(dpkg-query -W -f='${db:Status-Status}' "$p" 2> /dev/null)" = installed ] || continue
    sudo env DEBIAN_FRONTEND=noninteractive apt-get remove -y -q "$p"
    changed "removed $p"
done
# Ghostty needs OpenGL 4.3. The graphics of a virtual machine can have less, so
# there the processor draws. A program or a service can start it.
if systemd-detect-virt --quiet --vm; then
    # root_file FILE TEXT [MODE]
    root_file() {
        [ "$(cat "$1" 2> /dev/null)" != "$2" ] || return 0
        echo "$2" | sudo install -D -m "${3:-644}" /dev/stdin "$1"
        changed "$1"
    }
    root_file /usr/local/bin/ghostty $'#!/bin/sh\nLIBGL_ALWAYS_SOFTWARE=1 exec /usr/bin/ghostty "$@"' 755
    root_file /etc/systemd/user/app-com.mitchellh.ghostty.service.d/software.conf $'[Service]\nEnvironment=LIBGL_ALWAYS_SOFTWARE=1'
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

# The network. The Debian installer keeps the network card for itself, and then the
# desktop cannot show or change the connection. It has an effect after a restart.
# Without NetworkManager, the card would have no connection then.
if [ "$(systemctl is-enabled NetworkManager 2> /dev/null)" = enabled ]; then
    while read -r line; do changed "$line"; done < <(sudo python3 "$HERE/network-to-desktop.py")
fi

#------------------------------------------------------------------------------
# 3. Backup and the Recycle Bin, one time only
#------------------------------------------------------------------------------
if [ ! -e "$STATE/backup" ]; then
    mkdir -p "$STATE/backup"
    for f in kdeglobals kwinrc kcminputrc kxkbrc kglobalshortcutsrc baloofilerc dolphinrc plasma-org.kde.plasma.desktop-appletsrc plasmashellrc; do
        [ ! -f "$CONFIG/$f" ] || cp -p "$CONFIG/$f" "$STATE/backup/"
    done
    changed "saved your KDE config files in $STATE/backup"
    # A normal link, the same that the Explorer makes. Only on the first run, so
    # it stays away if the user deletes it.
    desktop="$(xdg-user-dir DESKTOP 2> /dev/null || echo "$HOME/Desktop")"
    mkdir -p "$desktop"
    printf '[Desktop Entry]\nType=Link\nName=Recycle Bin\nURL=winlike:/recycle-bin\nIcon=user-trash\n' > "$desktop/Recycle Bin - Shortcut.desktop"
    changed "Recycle Bin on the desktop"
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
# Without these, some kinds of text open in Vim.
for kind in text/plain text/markdown text/csv text/css text/x-log text/x-python text/x-csrc text/x-chdr text/x-c++src text/x-c++hdr \
    text/x-go text/rust application/json application/xml application/yaml application/toml application/javascript application/x-shellscript; do
    setting mimeapps.list "Default Applications" "$kind" featherpad.desktop
done
# Konqueror can open web pages too, and KDE takes one of the two if nobody says
# which. Only for a user without a choice: a later choice stays.
for kind in x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml; do
    [ -n "$(kreadconfig6 --file mimeapps.list --group "Default Applications" --key "$kind")" ] ||
        setting mimeapps.list "Default Applications" "$kind" firefox-esr.desktop
done
# "Open in Terminal" uses this. Its own process, so that it opens in the folder.
setting kdeglobals General TerminalApplication "ghostty --gtk-single-instance=false"
setting kdeglobals General TerminalService com.mitchellh.ghostty.desktop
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
# The menu of the taskbar: the one of KDE, and one section of ours. If our plugin
# is gone, the plugin of KDE comes back. A different plugin is a choice of the user.
plugin=org.kde.contextmenu
! ls /usr/lib/*/qt6/plugins/plasma/containmentactions/winlike.taskbarmenu.so > /dev/null 2>&1 || plugin=winlike.taskbarmenu
taskbar=(--file plasma-org.kde.plasma.desktop-appletsrc --group ActionPlugins --group 1 --key 'RightButton;NoModifier')
now="$(kreadconfig6 "${taskbar[@]}")"
if [ "$now" != "$plugin" ] && [[ "${now:-org.kde.contextmenu}" =~ ^(org\.kde\.contextmenu|winlike\.taskbarmenu)$ ]]; then
    kwriteconfig6 "${taskbar[@]}" "$plugin"
    changed "taskbar menu: $plugin"
fi
# Our style draws the menus. Without it, Breeze stays.
if ls /usr/lib/*/qt6/plugins/styles/winlike.so > /dev/null 2>&1; then
    setting kdeglobals KDE widgetStyle winlike
fi
# Icons. This makes the themes of all sets that have pictures. It selects our own set
# only if nobody made a choice before, so your choice stays: icons/winlike-icons use NAME
ICONS="$(realpath "$HERE/../icons/winlike-icons")"
made="$("$ICONS" build && "$ICONS" use winlike --once)" || die "cannot make the icon themes"
while read -r line; do [ -z "$line" ] || changed "$line"; done <<< "$made"
if [ "$(command -v winlike-icons)" != /usr/bin/winlike-icons ] && [ "$(readlink "$HOME/.local/bin/winlike-icons")" != "$ICONS" ]; then
    mkdir -p "$HOME/.local/bin"
    ln -sfn "$ICONS" "$HOME/.local/bin/winlike-icons"
    changed "the command winlike-icons in ~/.local/bin"
fi
# Pointers: Breeze, but a drag has the usual arrow. This selects the theme one time,
# and only in place of the default of KDE. A different choice of the user stays.
# X11 programs do not look in ~/.local/share/icons.
while read -r line; do changed "$line"; done < <(bash "$HERE/../pointers/make-theme.sh" "$HOME/.icons/winlike-pointers")
if [ ! -e "$STATE/pointers-set" ]; then
    now="$(kreadconfig6 --file kcminputrc --group Mouse --key cursorTheme)"
    [ "${now:-breeze_cursors}" != breeze_cursors ] || setting kcminputrc Mouse cursorTheme winlike-pointers
    touch "$STATE/pointers-set"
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
if [ $((red + green + blue)) -lt 384 ]; then theme=winlike-dark dark=true; else theme=winlike-light dark=false; fi
mkdir -p "$CONFIG/featherpad"
setting featherpad/fp.conf text darkColorScheme "$dark" # the page of FeatherPad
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
