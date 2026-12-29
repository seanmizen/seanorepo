#!/bin/bash
# Runs in the test VM, for capture-ours.sh.
XDG_RUNTIME_DIR="/run/user/$(id -u)"
export XDG_RUNTIME_DIR WAYLAND_DISPLAY=wayland-0
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
start() { systemd-run --user --quiet --collect --unit="$1" "${@:2}"; }
script() { # runs one KWin script
    printf '%s' "$1" > "$HOME/parity/kwin.js"
    n=$(qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting.loadScript "$HOME/parity/kwin.js" parity)
    qdbus6 org.kde.KWin "/Scripting/Script$n" org.kde.kwin.Script.run > /dev/null
    qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript parity > /dev/null
}
case "$1" in
on) kscreen-doctor output.Virtual-1.mode.1920x1080@60 > /dev/null 2>&1 ;;
off) kscreen-doctor output.Virtual-1.mode.1280x800@60 > /dev/null 2>&1 ;;
show) # COLOUR THEME PROGRAM
    start parity-back "$HOME/winlike-backdrop/build/winlike-backdrop" "$2"; sleep 1
    case "$4" in kwrite) start parity-app kwrite ;; *) start parity-app "$4" "--$3" "$HOME/parity/Alpha" ;; esac; sleep 2 ;;
focus) # app or back
    app=$(systemctl --user show -p MainPID --value parity-app); back=$(systemctl --user show -p MainPID --value parity-back)
    script "for (const w of workspace.windowList()) {
        if (w.pid === $back) { w.keepBelow = false; w.frameGeometry = {x: 0, y: 0, width: 1920, height: 1080}; if ('$2' === 'back') workspace.activeWindow = w; }
        if (w.pid === $app) { w.keepAbove = true; w.frameGeometry = {x: 200, y: 120, width: 1086, height: 633}; if ('$2' === 'app') workspace.activeWindow = w; } }" ;;
end) systemctl --user stop parity-app parity-back ;;
esac
