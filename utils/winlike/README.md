# Sean's Distro

A desktop for Debian 13 that looks and works like Windows 10. It uses KDE
Plasma on Wayland, themes of our own, and an Explorer of our own. The code name,
and the name of this directory, is winlike.

**Status:** at the start. The test VM, the setup script, the Explorer, the menu
style and the title bars exist.

## Rules

1. **Complete software.** Each part of ours has a fixed scope and an end. It
   uses only interfaces that promise not to break: Qt 6 and KDE Frameworks 6.
   It has no server, no telemetry and no updater.
2. **Attention to detail.** We measure Windows 10, write the numbers in
   [`docs/spec.md`](docs/spec.md), and test against them. "Looks similar" is
   not sufficient.
3. **Other people do the dangerous work.** We write no file operations. KIO
   (KDE) copies, moves and deletes. Debian updates it.
4. **No Microsoft files.** We measure. We do not copy.
5. **File access is apart from the interface.** The Explorer must be able to
   move to Windows. Its interface uses Qt only. All file work goes through one
   interface, with one implementation for each system. The full rule is in
   [`.claude/rules/winlike.md`](../../.claude/rules/winlike.md).

## Use it

On a Debian 13 machine, as your normal user:

```bash
sudo apt-get install -y git
git clone https://github.com/seanmizen/seanorepo.git ~/projects/seanorepo
bash ~/projects/seanorepo/utils/winlike/scripts/setup.sh
```

Then restart the computer. You can run `setup.sh` again at any time. If nothing
is different, it changes nothing.

After the restart, the desktop controls the network cards that the Debian installer
set up with plain DHCP or Wi-Fi. `setup.sh` leaves a card with other settings alone,
and tells you its name. The old file is `/etc/network/interfaces.before-winlike`.

### Manual steps

- Enter your password when `sudo` asks for it.
- Restart the computer after the first run.

## Test VM

The VM needs WSL on a Windows computer with VirtualBox 7.

```bash
scripts/test-vm/vm.sh create   # download Debian, install it, save a snapshot
scripts/test-vm/vm.sh start    # open the VM window
scripts/test-vm/vm.sh reset    # go back to the clean Debian. This loses all changes
```

Right Ctrl releases the keyboard. Right Ctrl+F is full screen. Windows probably
keeps Win+L.

`preseed.cfg.in` erases the disk of the VM and does not ask. Never use it to
install a real computer.

## Explorer

`explorer/` is sean's explorer. The program is `sexplorer`, a C++ program with
Qt Widgets. On Linux, KIO does the file work. The window, the address row, the
eight views of Windows, and the navigation pane work. A drag of a folder
from the address bar or the navigation pane makes a pin or a link. The search box finds
names in the folder and its subfolders. At the same time, ripgrep finds text in
local files, and a second pane shows it. The ribbon and the preview pane are not
there yet. [`docs/explorer-checklist.md`](docs/explorer-checklist.md)
lists each Windows 10 item, and what we do with it.

To get it as a package, see [Packages](#packages). To work on it:

```bash
sudo bash scripts/build-deb.sh --install-deps
cmake -S explorer -B explorer/build -G Ninja && cmake --build explorer/build
ctest --test-dir explorer/build --output-on-failure
explorer/build/sexplorer ~/Documents   # --light, --dark, or as the desktop
```

`-DSANITIZE=ON` adds the memory checks. Use it for the tests.

| Directory | Contains | Links |
|---|---|---|
| `explorer/src/files/` | `Files`, the interface to the system, and plain data | Qt Gui |
| `explorer/src/ui/` | All that the user sees | Qt Widgets, `files` |
| `explorer/src/kde/` | `KdeFiles`, the implementation for Linux | KDE Frameworks, `files` |

`main.cpp` chooses the implementation. The test `boundary` fails if `ui` or
`files` uses KDE, a file or a path. The test `memory` runs the interface with
no KDE, on files in memory that have the paths of Windows. To move the Explorer
to a new system, write one more `Files`. The rules for work that ends later are
in `task.h`.

The main thread must never wait for a disk. The tests `freeze` and `freeze-memory`
fail if an action stops the window for more than 100 ms. They also use a disk that
is slow on purpose. The actions that are still too slow are expected failures
there, with the reason. The test `places` has disks that never answer: the window
opens, the other drives show, and the program ends at once.

## Menus

Each program draws its own menus in Linux, but nearly all Qt and KDE programs
ask the style of the desktop to do it. `style/` is a small style that draws
menus and the selection box as in Windows 10. Breeze draws all the rest. Thus the Explorer, Dolphin
and the desktop have the same menu and box. Without this style, the Explorer has the
menus of the user's own desktop.

```bash
cmake -S style -B style/build -G Ninja -DCMAKE_INSTALL_PREFIX=/usr && cmake --build style/build
sudo cmake --install style/build   # then run scripts/setup.sh again
```

Entries such as Compress and Extract come from the program that does the work
(Ark). If the user uninstalls it, the entries go. `setup.sh` hides the entries
that most users do not need. To show them again, open Dolphin, Configure,
Context Menu.

Firefox, GTK and Flatpak programs do not use this style.

## Icons

`icons/` has the icon sets: the icons of KDE, our own, and those of a Windows that you
have. `winlike-icons use NAME` changes them at once. `setup.sh` keeps your choice.
[icons/README.md](icons/README.md) tells how to get the Windows set, and how to add a set.

`fonts/winlike-fonts` gives all programs Segoe UI, from a Windows that you have. The font
belongs to Microsoft, so it stays on your computer and is never in this repository. Without
it, winlike uses Open Sans.

```bash
fonts/winlike-fonts take /mnt/c/Windows   # in WSL, or from a disk with Windows
fonts/winlike-fonts use segoe             # and "use default" goes back
```

## Title bars

`decoration/` contains our title bar theme for KWin, dark and light. `setup.sh`
installs both and selects the one for your colour scheme. If you change the
colour scheme, run `setup.sh` again. Log out and log in to see the change in
all windows. Our Explorer draws its own title bar and does not use the theme.

Programs that draw their own title bar do not use the theme either. For GTK
programs, KDE sets the order of the buttons. It also copies our button pictures,
but only for the GTK theme Breeze, and it makes them square.

`docs/spec.md` gives the sizes, and shows which values are not measured.
`docs/linux-and-windows.md` lists where Linux and Windows differ, and what we do.

## Packages

`debian/` makes six packages for Debian 13, on amd64 and arm64:

| Package | Contains |
|---|---|
| `sexplorer` | the Explorer |
| `winlike-style` | the menu style |
| `winlike-taskbar` | one more section in the right-click menu of the taskbar |
| `winlike-decoration` | the title bars, dark and light |
| `winlike-icons` | our icon set, and the command `winlike-icons` that changes the set |
| `winlike-pointers` | the usual arrow for a drag. Breeze gives all other pointers |

There are two ways to get them.

**Build them on your computer.** One command installs the build dependencies,
builds, runs all tests, and installs the Explorer:

```bash
bash explorer/build.sh         # --all adds the menu style and the title bars
```

**Take them from GitHub.** The workflow
[Packages (winlike)](../../.github/workflows/winlike-packages.yml) builds and
tests them for each change. Open a run, and download `winlike-amd64` or
`winlike-arm64`. You must be logged in to GitHub, and GitHub deletes them after
30 days. Then, in the directory of the download:

```bash
sha256sum -c SHA256SUMS && sudo apt install ./*.deb
```

A package replaces the files of an earlier `cmake --install`. The version
contains the time of the commit, so a later build upgrades an earlier one.
`sudo apt remove sexplorer` removes the Explorer. It does not remove your
settings in `~/.config/sexplorer`.

`setup.sh` does not install the packages. The package of the title bars does not
change the copy that `setup.sh` makes in your home directory, and KWin uses that
copy first.

## winlike and debbie

[debbie](../debbie/README.md) sets up servers. winlike can use its permanent
script paths in `utils/debbie/scripts/`. debbie never uses winlike.

## Credits

Ideas came from [We10XOS-kde](https://github.com/yeyushengfan258/We10XOS-kde),
[Win10OS-kde](https://github.com/yeyushengfan258/Win10OS-kde) and
[windows10-kde-decoration](https://github.com/SourLemonJuice/windows10-kde-decoration).
winlike contains no files from them. An older winlike (labwc and LXQt) is in
the git history.
