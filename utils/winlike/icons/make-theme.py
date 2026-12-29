#!/usr/bin/env python3
"""Makes the icon theme "winlike": our own pictures, and Breeze for all others.

Where: setup.sh and debian/rules start it. It needs breeze-icon-theme.
Usage: make-theme.py DEST [BREEZE]

KDE makes a name shorter before it asks the parent theme: with "folder" in our
theme, "folder-new" gives our folder and not the picture of Breeze. For a folder
in a list that is correct. For a command it is not, so those names get a link to
Breeze.
"""
import sys
from pathlib import Path

GRADIENTS = """<defs><linearGradient id="b" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#e8a92c"/><stop offset="1" stop-color="#cf8a17"/></linearGradient><linearGradient id="f" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ffe59a"/><stop offset="1" stop-color="#f8c23f"/></linearGradient></defs>"""
FOLDER = GRADIENTS + """
<path fill="url(#b)" d="M5.500 8h11.200a3 3 0 0 1 2.100.900L22 12h20.500a2.500 2.500 0 0 1 2.500 2.500V37H3V10.500A2.500 2.500 0 0 1 5.500 8z"/>
<path fill="url(#f)" d="M5.500 17H18a3 3 0 0 0 2-.800l1.200-1.100a3 3 0 0 1 2-.800H42.500A2.500 2.500 0 0 1 45 16.800V38.500A2.500 2.500 0 0 1 42.500 41h-37A2.500 2.500 0 0 1 3 38.500v-19A2.500 2.500 0 0 1 5.500 17z"/>
<path fill="none" stroke="#fff3c9" stroke-width=".700" d="M3.800 19.500a1.800 1.800 0 0 1 1.700-2.100H18.200a3 3 0 0 0 2-.800l1.200-1.100a3 3 0 0 1 2-.800H42.500"/>
"""
# On whole pixels, because half pixels are not sharp at this size.
SMALL = GRADIENTS + """
<path fill="url(#b)" d="M1 2.500a.500.500 0 0 1 .500-.500H6l1.500 2h7a.500.500 0 0 1 .500.500V13H1z"/>
<path fill="url(#f)" d="M1 6h6l1-1h7v8.500a.500.500 0 0 1-.500.500h-13a.500.500 0 0 1-.500-.500z"/>
<path fill="#fff3c9" d="M1 6h6v1H1zM8 5h7v1H8z"/>
"""
# The symbols of the folders of the user, at the right, below.
SYMBOLS = {
    "documents": '<path fill="#fff" d="M29 22h7l4 4v12H29z"/><path fill="#c3d3e0" d="M36 22l4 4h-4z"/><path stroke="#2e87cf" stroke-width="1.200" d="M31 28.500h7M31 31.500h7M31 34.500h5"/>',
    "download": '<path fill="#1f7fd0" d="M32.500 22h5v7.500h4L35 37.500l-6.500-8h4z"/>',
    "music": '<path fill="#1f7fd0" d="M33 23.500l7-1.500v11.500a2.800 2.400 0 1 1-1.500-2.100v-6l-4 .900v8.700a2.800 2.400 0 1 1-1.500-2.100z"/>',
    "pictures": '<path fill="#fff" d="M27 23h14v14H27z"/><path fill="#7cc4f4" d="M28 24h12v12H28z"/><path fill="#2f8f4e" d="M28 36v-3l3.500-4 3 3.500 2-2 3.500 3.500v2z"/><circle cx="37" cy="27" r="1.500" fill="#fff3c9"/>',
    "videos": '<path fill="#3a4350" d="M27 24h14v12H27z"/><path fill="#fff" d="M32 26.800l5.500 3.200-5.500 3.200z"/>',
}
# KDE and the programs use all of these names for one folder.
ALSO = {
    "folder": ["inode-directory", "folder-open"],
    "folder-documents": [], "folder-download": ["folder-downloads"], "folder-music": ["folder-sound"],
    "folder-pictures": ["folder-image", "folder-images", "folder-picture"], "folder-videos": ["folder-video"],
}
# The Start button. The style gives it the colour of the text, as in Breeze. Plasma
# asks for these names, so a change to the theme Breeze brings its logo back.
START = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24"><defs><style type="text/css" id="current-color-scheme">.ColorScheme-Text{color:#232629;}</style></defs><path class="ColorScheme-Text" fill="none" stroke="currentColor" stroke-width="2.600" stroke-linecap="round" d="M17.500 6.800C16 4.600 13.800 4 12 4 9 4 6.800 5.500 6.800 8c0 5.200 10.700 2.900 10.700 8 0 2.500-2.500 4-5.500 4-2.200 0-4.500-.800-5.700-3"/></svg>
"""
START_NAMES = ["start-here", "start-here-kde", "start-here-kde-plasma"]
INDEX = """[Icon Theme]
Name=winlike
Comment=Folders as in Windows 10. Breeze gives all other icons
Inherits=breeze
Example=folder
FollowsColorScheme=true
Directories=places/16,places/scalable{more}

[places/16]
Size=16
Context=Places
Type=Fixed

[places/scalable]
Size=48
MinSize=17
MaxSize=1024
Context=Places
Type=Scalable
"""


def sections(index: str) -> dict[str, str]:
    found, name = {}, ""
    for line in index.splitlines():
        if line.startswith("["):
            name = line.strip("[]")
            found[name] = ""
        elif name:
            found[name] += line + "\n"
    return found


def main() -> None:
    dest = Path(sys.argv[1])
    breeze = Path(sys.argv[2] if len(sys.argv) > 2 else "/usr/share/icons/breeze")
    wanted: dict[str, str | Path] = {}
    for size, box, folder in (("16", 16, SMALL), ("scalable", 48, FOLDER)):
        for name, also in ALSO.items():
            symbol = "" if size == "16" else SYMBOLS.get(name.removeprefix("folder-"), "")
            text = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {box} {box}" width="{box}" height="{box}">{folder}{symbol}</svg>\n'
            for n in [name, *also]:
                wanted[f"places/{size}/{n}.svg"] = text
    for name in START_NAMES:
        for end in ("", "-symbolic"):
            for size in ("16", "scalable"):
                wanted[f"places/{size}/{name}{end}.svg"] = START
    # The commands, and the line drawings that take the colour of the text.
    ours = {Path(p).stem for p in wanted}
    groups = sections((breeze / "index.theme").read_text())
    linked = {}
    for group, text in groups.items():
        if "@" in group or not (breeze / group).is_dir():
            continue
        for icon in sorted((breeze / group).glob("folder*.svg")):
            if icon.stem not in ours and (group.startswith("actions/") or icon.stem.endswith("-symbolic")):
                wanted[f"{group}/{icon.name}"] = icon
                linked[group] = text
    index = INDEX.format(more="".join("," + g for g in linked))
    wanted["index.theme"] = index + "".join(f"\n[{g}]\n{t.strip()}\n" for g, t in linked.items())

    for path in dest.rglob("*") if dest.exists() else []:
        if (path.is_symlink() or path.is_file()) and str(path.relative_to(dest)) not in wanted:
            path.unlink()  # from an older version of the theme
    changed = False
    for name, what in wanted.items():
        path = dest / name
        if isinstance(what, Path):
            same = path.is_symlink() and path.readlink() == what
        else:
            same = path.is_file() and not path.is_symlink() and path.read_text() == what
        if same:
            continue
        changed = True
        path.parent.mkdir(parents=True, exist_ok=True)
        path.unlink(missing_ok=True)
        path.symlink_to(what) if isinstance(what, Path) else path.write_text(what)
    if changed:
        print(f"icon theme in {dest}")


if __name__ == "__main__":
    main()
