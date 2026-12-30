#!/bin/bash
# vm.sh: makes and controls the winlike test VM in VirtualBox on Windows.
#
# Where: WSL, on a Windows computer that has VirtualBox 7.
# Why:   setup.sh must work on a bare Debian 13. The snapshot "clean" is that
#        bare Debian, so each test can start from the same state.
#
# Usage:
#   vm.sh create         download Debian, install it, take the snapshot "clean"
#   vm.sh start          start the VM in a window
#   vm.sh stop           shut the VM down
#   vm.sh reset          go back to the snapshot "clean". It asks for no
#                        confirmation, and all changes in the VM are lost.
#   vm.sh ssh [COMMAND]  open a shell in the VM, or run COMMAND
#   vm.sh push SRC DEST  copy a directory into the VM, over the files in DEST
#   vm.sh autologin      after setup.sh: log in with no password at each start
#   vm.sh explorer       build ../../explorer in the VM and run its tests
#   vm.sh demo [FOLDER]  open the Explorer on the desktop of the VM
#   vm.sh shot FILE      save a screenshot of the VM as a PNG
#   vm.sh keys CODE...   send keyboard scan codes (hexadecimal) to the VM
#
# Settings (environment): WINLIKE_VM_DIR, a directory on a Windows drive, and
# WINLIKE_VM_CPUS.
set -euo pipefail

VM=winlike-test
VM_USER=winlike
PORT=2223
ISO_VERSION=13.8.0
ISO_SHA512=825d85a068532854f81c2d99a1890d8dfa969beeafd2ace976d86fb22ca5a3b0e4012f8b681682e668db3b883bd5f4e3dcdbdb2685f945a27aef0230558eaadb
DIR="${WINLIKE_VM_DIR:-/mnt/d/winlike-vm}"
VBOX="/mnt/c/Program Files/Oracle/VirtualBox/VBoxManage.exe"
WSSH=/mnt/c/Windows/System32/OpenSSH/ssh.exe
WKEYGEN=/mnt/c/Windows/System32/OpenSSH/ssh-keygen.exe

HERE="$(cd "$(dirname "$0")" && pwd)"
ISO="$DIR/debian-$ISO_VERSION-amd64-netinst.iso"

die() { echo "ERROR: $*" >&2; exit 1; }
log() { echo "[vm] $*"; }
vbox() { "$VBOX" "$@" < /dev/null | tr -d '\r'; }
state() { vbox showvminfo "$VM" --machinereadable | sed -n 's/^VMState="\(.*\)"/\1/p'; }

# The VM port is on the loopback address of Windows, which WSL cannot reach.
# Thus the SSH client is the Windows one.
vm_ssh() {
    "$WSSH" -i "$(wslpath -w "$DIR/id_ed25519")" -p "$PORT" \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL \
        -o LogLevel=ERROR -o ConnectTimeout=5 "$VM_USER@127.0.0.1" "$@"
}

wait_state() { # STATE SECONDS
    local end=$((SECONDS + $2))
    until [ "$(state)" = "$1" ]; do
        [ "$SECONDS" -lt "$end" ] || die "the VM did not reach the state '$1' in $2 s"
        sleep 5
    done
}

wait_ssh() {
    local end=$((SECONDS + 240))
    until vm_ssh true < /dev/null 2> /dev/null; do
        [ "$SECONDS" -lt "$end" ] || die "no SSH from the VM in 240 s"
        sleep 3
    done
}

create() {
    ! vbox showvminfo "$VM" > /dev/null 2>&1 || die "the VM '$VM' exists. To make it again, remove it in VirtualBox first"
    mkdir -p "$DIR"
    if [ ! -f "$ISO" ]; then
        log "Downloading Debian $ISO_VERSION"
        curl -fL --retry 3 -o "$ISO.part" "https://cdimage.debian.org/cdimage/release/$ISO_VERSION/amd64/iso-cd/$(basename "$ISO")" \
            || curl -fL --retry 3 -o "$ISO.part" "https://cdimage.debian.org/cdimage/archive/$ISO_VERSION/amd64/iso-cd/$(basename "$ISO")"
        mv "$ISO.part" "$ISO"
    fi
    echo "$ISO_SHA512  $ISO" | sha512sum -c --quiet || die "wrong checksum: $ISO"

    # The Windows program makes the key, so Windows gives it the file
    # permissions that the Windows SSH client wants.
    [ -f "$DIR/id_ed25519" ] || "$WKEYGEN" -q -t ed25519 -N "" -C "$VM" -f "$(wslpath -w "$DIR")\\id_ed25519" < /dev/null
    [ -f "$DIR/password" ] || (umask 077; head -c 12 /dev/urandom | base64 | tr -d '+/=' > "$DIR/password")
    sed "s|@SSH_KEY@|$(tr -d '\r\n' < "$DIR/id_ed25519.pub")|" "$HERE/preseed.cfg.in" > "$DIR/preseed.cfg"

    log "Making the VM"
    local wdir; wdir="$(wslpath -w "$DIR")"
    vbox createvm --name "$VM" --ostype Debian13_64 --basefolder "$wdir" --register
    # VirtualBox and WSL share the virtualization of the CPU. With the default
    # paravirtualization (KVM), the clock of the guest stopped, and the guest
    # did not continue.
    vbox modifyvm "$VM" --cpus "${WINLIKE_VM_CPUS:-4}" --paravirt-provider none --memory 6144 --vram 128 --graphicscontroller vmsvga \
        --accelerate-3d on --audio-enabled off --mouse usbtablet --rtc-use-utc on \
        --clipboard-mode disabled --drag-and-drop disabled \
        --nic1 nat --nat-pf1 "ssh,tcp,127.0.0.1,$PORT,,22"
    vbox createmedium disk --filename "$wdir\\$VM\\$VM.vdi" --size 40960
    vbox storagectl "$VM" --name SATA --add sata --controller IntelAhci --portcount 2 --bootable on
    vbox storageattach "$VM" --storagectl SATA --port 0 --device 0 --type hdd --medium "$wdir\\$VM\\$VM.vdi"

    log "Installing Debian. This takes some minutes."
    vbox unattended install "$VM" --iso "$(wslpath -w "$ISO")" \
        --user "$VM_USER" --full-user-name Winlike --user-password-file "$(wslpath -w "$DIR/password")" \
        --hostname "$VM.local" --locale en_GB --country GB --time-zone Europe/London \
        --script-template "$(wslpath -w "$DIR/preseed.cfg")" --start-vm headless
    sleep 20
    wait_state poweroff 3600

    log "Checking that it starts"
    vbox startvm "$VM" --type headless
    wait_ssh
    vm_ssh 'grep PRETTY /etc/os-release; sudo -n true && echo "sudo OK"' < /dev/null
    stop
    vbox snapshot "$VM" take clean --description "Bare Debian $ISO_VERSION, before setup.sh"
    log "Done. Next: vm.sh start"
}

autologin() {
    # shellcheck disable=SC2016 # $USER is for the shell in the VM
    vm_ssh 'sudo mkdir -p /etc/sddm.conf.d
        printf "[Autologin]\\nUser=%s\\nSession=plasma\\n" "$USER" | sudo tee /etc/sddm.conf.d/winlike-test-vm.conf > /dev/null
        kwriteconfig6 --file kscreenlockerrc --group Daemon --key Autolock --type bool false' < /dev/null
}

push() { # SRC DEST
    tar -C "$1" --exclude='build*' -cf - . | vm_ssh "mkdir -p -- '$2' && tar -C '$2' -xf -"
}

explorer() {
    # winlike-explorer is the old name of the whole directory.
    vm_ssh 'rm -rf -- new-source winlike-explorer'
    push "$HERE/../../explorer" new-source/sexplorer
    push "$HERE/../../style" new-source/winlike-style
    push "$HERE/../../taskbar" new-source/winlike-taskbar
    vm_ssh 'set -e
        dpkg-query -W rsync ripgrep libkf6kio-dev ninja-build g++ cmake extra-cmake-modules libplasma-dev > /dev/null 2>&1 ||
            sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q rsync ripgrep cmake g++ ninja-build qt6-base-dev libkf6kio-dev extra-cmake-modules libplasma-dev
        # Two worktrees can have different versions of a file, and the newer one
        # can have the older date. So compare the content, and give a file that
        # changed the date of now. --delete removes a file that moved.
        for d in sexplorer winlike-style winlike-taskbar; do
            rsync -rlp --checksum --delete --exclude="/build*/" "new-source/$d/" "$d/"
        done
        rm -rf -- new-source
        cd sexplorer
        cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr > /dev/null
        cmake --build build
        # A look at the clock takes 30 us in this VM, and 0.2 us on a computer.
        WINLIKE_SLOW=4 ctest --test-dir build -j "$(nproc)" --output-on-failure
        sudo cmake --install build > /dev/null
        for d in winlike-style winlike-taskbar; do
            cd "../$d"
            cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr > /dev/null
            cmake --build build
            ctest --test-dir build --output-on-failure
            sudo cmake --install build
        done' < /dev/null
    vm_ssh 'bash -s' < "$HERE/../rename-explorer.sh"
    pin
}
# Adds the Explorer to the taskbar of the running desktop. The other entries stay.
pin() {
    vm_ssh 'cat > ~/pin.js' << 'JS'
const entry = "applications:sexplorer.desktop";
const first = "applications:systemsettings.desktop,applications:org.kde.discover.desktop,preferred://filemanager,preferred://browser";
for (const panel of panels()) for (const w of panel.widgets("org.kde.plasma.icontasks")) {
    w.currentConfigGroup = ["General"];
    const list = String(w.readConfig("launchers", first) || first).split(",");
    if (!list.includes(entry)) w.writeConfig("launchers", [entry].concat(list));
}
JS
    # shellcheck disable=SC2016  # The VM expands this text.
    vm_ssh 'export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u)/bus
        kbuildsycoca6 > /dev/null 2>&1 || true
        qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$(cat ~/pin.js)"' < /dev/null
}

stop() {
    [ "$(state)" = running ] || return 0
    vm_ssh 'sudo systemctl poweroff' < /dev/null || true
    wait_state poweroff 120
}

case "${1:-}" in
    create) create ;;
    start) [ "$(state)" = running ] || vbox startvm "$VM" --type gui; wait_ssh ;;
    stop) stop ;;
    reset)
        [ "$(state)" != running ] || vbox controlvm "$VM" poweroff
        sleep 2
        vbox snapshot "$VM" restore clean ;;
    ssh) shift; vm_ssh "$@" ;;
    push)
        [ $# -eq 3 ] || die "usage: vm.sh push SRC DEST"
        push "$2" "$3" ;;
    autologin) autologin ;;
    explorer) explorer ;;
    # systemd-run gives the program the environment of the desktop session.
    demo) vm_ssh "export XDG_RUNTIME_DIR=/run/user/\$(id -u); systemd-run --user --quiet --collect --working-directory=\$HOME \$HOME/sexplorer/build/sexplorer ${2:-Documents}" ;;
    shot)
        [ $# -eq 2 ] || die "usage: vm.sh shot FILE"
        vbox controlvm "$VM" screenshotpng "$(wslpath -w "$DIR")\\shot.png"
        cp "$DIR/shot.png" "$2" ;;
    keys) shift; vbox controlvm "$VM" keyboardputscancode "$@" ;;
    *) sed -n '2,/^set -euo/{/^#/s/^# \{0,1\}//p}' "$0"; exit 2 ;;
esac
