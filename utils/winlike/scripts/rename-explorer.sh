#!/bin/bash
# rename-explorer.sh: moves what belongs to "winlike-explorer", the old name of
# the Explorer, to "sexplorer".
#
# Where: on the machine that has the Explorer, as your normal user.
# When:  setup.sh and vm.sh run it. A second run changes nothing. It does
#        nothing until sexplorer is installed.
#
# It moves the settings and the taskbar pin, then it removes the three old
# files that our own install made. It prints one line for each change.
#
# Usage: bash rename-explorer.sh
set -euo pipefail

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
PREFIX="${SEXPLORER_PREFIX:-/usr}" # the tests use a different one
[ -x "$PREFIX/bin/sexplorer" ] || exit 0

old="$CONFIG/winlike/explorer.conf"
new="$CONFIG/sexplorer/sexplorer.conf"
if [ -f "$old" ] && [ ! -e "$new" ]; then
    mkdir -p "$CONFIG/sexplorer"
    mv -- "$old" "$new"
    rmdir -- "$CONFIG/winlike" 2> /dev/null || true
    echo "settings of the Explorer: $new"
fi

taskbar="$CONFIG/plasma-org.kde.plasma.desktop-appletsrc"
if grep -qs 'applications:winlike-explorer\.desktop' "$taskbar"; then
    # A running desktop writes its own file, so ask it. Without a desktop, change the file.
    script='for (const panel of panels()) for (const w of panel.widgets("org.kde.plasma.icontasks")) {
        w.currentConfigGroup = ["General"];
        const old = "applications:winlike-explorer.desktop", now = "applications:sexplorer.desktop";
        const list = String(w.readConfig("launchers", "")).split(",");
        if (list.includes(old)) w.writeConfig("launchers", list.map(x => x === old ? now : x).filter((x, i, all) => all.indexOf(x) === i));
    }'
    export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"
    qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$script" > /dev/null 2>&1 ||
        sed -i 's/applications:winlike-explorer\.desktop/applications:sexplorer.desktop/g' "$taskbar"
    echo "taskbar pin of the Explorer"
fi

for f in bin/winlike-explorer share/applications/winlike-explorer.desktop share/icons/hicolor/scalable/apps/winlike-explorer.svg; do
    [ -f "$PREFIX/$f" ] || continue
    if [ -w "$PREFIX/$f" ] && [ -w "$(dirname "$PREFIX/$f")" ]; then rm -- "$PREFIX/$f"; else sudo rm -- "$PREFIX/$f"; fi
    echo "removed the old $PREFIX/$f"
done
