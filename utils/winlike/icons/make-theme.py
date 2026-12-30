#!/usr/bin/env python3
"""Makes the icon theme "winlike" from list.toml: our pictures, and Breeze for all others.

Where: setup.sh and debian/rules start it. It needs breeze-icon-theme.
Usage: make-theme.py DEST [BREEZE]

KDE makes a name shorter before it asks the parent theme: with "folder" in our
theme, "folder-new" gives our folder and not the picture of Breeze. And with
"audio-x-generic", the speaker "audio-volume-muted" gives a page of music. So each
such name that the list does not have gets a link to Breeze.
"""
import re
import sys
import tomllib
from fnmatch import fnmatchcase
from pathlib import Path

HERE = Path(__file__).resolve().parent
# Which names a program asks for with no picture in Breeze.
NOT_IN_BREEZE = {"font-x-generic"}
INDEX = """[Icon Theme]
Name=winlike
Comment=Icons as in Windows 10. Breeze gives the others
Inherits=breeze
Example=folder
FollowsColorScheme=true
Directories={all}
"""
SMALL = "\n[{context}/16]\nSize=16\nContext={name}\nType=Fixed\n"
LARGE = "\n[{context}/scalable]\nSize=48\nMinSize=17\nMaxSize=1024\nContext={name}\nType=Scalable\n"
CONTEXTS = {"places": "Places", "devices": "Devices", "mimetypes": "MimeTypes", "apps": "Applications", "actions": "Actions", "status": "Status", "emblems": "Emblems"}


def groups_of(theme: Path) -> dict[str, str]:
    parts = re.split(r"^\[(.+)\]$", (theme / "index.theme").read_text(), flags=re.M)
    groups = dict(zip(parts[1::2], parts[2::2]))
    return {g: t.strip() for g, t in groups.items() if "@" not in g and (theme / g).is_dir()}


def names_for(pattern: str, known: set[str]) -> list[str]:
    if "*" not in pattern:
        return [pattern]
    line_drawings = pattern.endswith("-symbolic")
    return [n for n in known if fnmatchcase(n, pattern) and n.endswith("-symbolic") == line_drawings]


def picture(name: str, small: bool) -> str:
    own = HERE / "pictures" / f"{name}-16.svg"
    path = own if small and own.exists() else HERE / "pictures" / f"{name}.svg"
    if not path.exists():
        sys.exit(f"make-theme.py: list.toml has the picture '{name}', but {path} does not exist")
    return path.read_text()


def hides(name: str, ours: set[str]) -> bool:
    """True if KDE would take one of our icons for this name of Breeze."""
    words = name.split("-")
    shorter = {"-".join(words[:i]) for i in range(1, len(words))}
    return not ours.isdisjoint(shorter | {f"{words[0]}-x-generic"})


def theme(breeze: Path) -> dict[str, str | Path]:
    groups = groups_of(breeze)
    files = {g: sorted((breeze / g).glob("*.svg")) for g in groups}
    wanted: dict[str, str | Path] = {}
    ours: set[str] = set()
    contexts = []
    with (HERE / "list.toml").open("rb") as f:
        entries = tomllib.load(f)
    for context, lines in entries.items():
        if context not in CONTEXTS:
            sys.exit(f"make-theme.py: list.toml has the unknown group [{context}]")
        known = {p.stem for g in groups if g.startswith(context + "/") for p in files[g]} | NOT_IN_BREEZE
        chosen: dict[str, tuple[tuple[bool, int], object]] = {}
        for pattern, source in lines.items():
            rank = ("*" not in pattern, len(pattern))
            for name in names_for(pattern, known):
                if name not in chosen or chosen[name][0] < rank:
                    chosen[name] = (rank, source)
        for name, (_, source) in chosen.items():
            if source in ("kde", "app"):
                continue
            large, small = source if isinstance(source, list) else (source, source)
            wanted[f"{context}/16/{name}.svg"] = picture(small, True)
            wanted[f"{context}/scalable/{name}.svg"] = picture(large, False)
            ours.add(name)
        if any(p.startswith(context + "/") for p in wanted):
            contexts.append(context)

    linked = {}
    for group, paths in files.items():
        for path in paths:
            if path.stem not in ours and hides(path.stem, ours):
                wanted[f"{group}/{path.name}"] = path
                # Breeze has places/16 too, and we have a group with that name.
                linked[group] = groups[group]
    own = [f"{c}/{size}" for c in contexts for size in ("16", "scalable")]
    more = [g for g in linked if g not in own]
    index = INDEX.format(all=",".join(own + more))
    for c in contexts:
        index += SMALL.format(context=c, name=CONTEXTS[c]) + LARGE.format(context=c, name=CONTEXTS[c])
    wanted["index.theme"] = index + "".join(f"\n[{g}]\n{linked[g]}\n" for g in more)
    return wanted


def main() -> None:
    dest = Path(sys.argv[1])
    wanted = theme(Path(sys.argv[2] if len(sys.argv) > 2 else "/usr/share/icons/breeze"))
    for path in list(dest.rglob("*")) if dest.exists() else []:
        if (path.is_symlink() or path.is_file()) and str(path.relative_to(dest)) not in wanted:
            path.unlink()  # from an older version of the theme
    changed = 0
    for name, what in wanted.items():
        path = dest / name
        if isinstance(what, Path):
            same = path.is_symlink() and path.readlink() == what
        else:
            same = path.is_file() and not path.is_symlink() and path.read_text() == what
        if same:
            continue
        changed += 1
        path.parent.mkdir(parents=True, exist_ok=True)
        path.unlink(missing_ok=True)
        path.symlink_to(what) if isinstance(what, Path) else path.write_text(what)
    if changed:
        print(f"icon theme: {changed} files in {dest}")


if __name__ == "__main__":
    main()
