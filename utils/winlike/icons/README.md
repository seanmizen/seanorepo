# Icon sets

A set is a folder with a `list.toml`. The command `winlike-icons` makes an icon theme
from it, and changes the desktop to it.

```bash
winlike-icons list            # the sets, with * at the present one
winlike-icons use windows     # the change shows at once
winlike-icons use winlike
winlike-icons use kde
```

`setup.sh` puts the command in `~/.local/bin`. The package `winlike-icons` has it in
`/usr/bin`. From the repository, use `utils/winlike/icons/winlike-icons`.

| Set | Theme | What it does not have comes from |
|---|---|---|
| `kde` | `breeze`, with no change | |
| `winlike` | `winlike`, our own pictures | `kde` |
| `windows` | `winlike-windows`, the pictures of your own Windows 10 | `winlike`, then `kde` |

## The set of Windows

The pictures belong to Microsoft. This repository and the packages have only a list of
names. You take the pictures from a Windows that you have, and they stay on your computer.

```bash
sudo apt install python3-pefile python3-fonttools python3-pil
utils/winlike/icons/windows-pictures.py /mnt/c/Windows   # in WSL, or from a disk with Windows
winlike-icons use windows
```

If Linux cannot read the disk of Windows, run `windows-files.ps1` on Windows. Copy the
folder that it makes, and give that folder to `windows-pictures.py`. Only this way gives the
pictures of programs such as Word and Settings. Windows shows them for a file type, but
they are not in the files of Windows. You can give both folders.

- The sizes are those of Windows: 16, 24, 32, 48, 64 and 256 px. For 22 px, which KDE uses,
  the 20 px picture gets a border of 1 px, so that it stays sharp.
- White symbols, for example the network and the sound, become drawings with the same
  pixels in the colour of the text. Thus they also show on a light panel.
- This set is an exact copy, to compare the two desktops. The Start button has the logo of
  Windows, and a program has the icon of the same program in Windows: Spectacle has that of
  the Snipping Tool. Ghostty and Firefox keep their logos.
- To keep our S and all logos, copy `sets/windows/list.toml` to
  `~/.local/share/winlike/icons/windows/`, set `logos = false` in it, and run `winlike-icons build`.
- A file type shows what your Windows shows, so another program can give its icon.

`scripts/picture-check.py` stops a commit or a package with such a picture. The hook, the CI
and the build of the packages run it. It knows a picture by the mark that
`windows-pictures.py` puts in it. In `utils/winlike` it also stops each picture of pixels.
It does not know a picture that you copy from Windows by hand to a different project.

## Add a set

No code changes. Make a folder in `~/.local/share/winlike/icons/`, or in `sets/` if the
set is for all users. The name of the folder is the name of the set.

For a theme that is installed, three lines are sufficient:

```toml
[set]
title = "Papirus"
theme = "Papirus"
```

For your own pictures, add a parent and the lines, and put the pictures in `pictures/`:

```toml
[set]
title = "My icons"
theme = "my-icons"        # the name of the theme that this makes
parent = "winlike"        # the set for all other names

[places]
folder = "box"            # pictures/box.svg, and pictures/box-16.svg for 16 px
"folder-*" = "box"        # each name that fits. An exact name wins, then the longer pattern
folder-red = "kde"        # the parent keeps this one

[apps]
firefox-esr = "app"       # the program keeps its own icon
```

- The groups are `places`, `devices`, `mimetypes`, `actions`, `status`, `emblems`,
  `preferences` and `apps`.
- `name.svg` is for all sizes. `name-16.svg` or `name-48.png` is for one size.
- A line drawing with `class="ColorScheme-Text"` and `currentColor` gets the colour of the text.
- KDE makes a name shorter before it asks the parent: "folder-new" would show "folder". The
  builder finds each such name, and makes a link to the correct parent.
- A line with a picture that does not exist is an error, and nothing changes.

A set has only icons. Pointers are a different kind of theme. A set can get a line for
one in `[set]` later.

## Test

```bash
cmake -S utils/winlike/icons/tests -B /tmp/icons-build -G Ninja && cmake --build /tmp/icons-build
ctest --test-dir /tmp/icons-build --output-on-failure
/tmp/icons-build/icons-of --sheet sheet.png breeze,winlike folder edit-copy   # look at the sets side by side
```

In the tests, KDE itself looks for each name. A sheet with the set of Windows has the
pictures of Microsoft in it, so do not publish it.
