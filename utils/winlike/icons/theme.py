"""Makes an icon theme from a set. The command winlike-icons uses this.

A set is a folder with a list.toml, and with pictures/ if it has its own pictures.
README.md in this folder tells how to add one.

KDE makes a name shorter before it asks the parent theme: with "folder" in our
theme, "folder-new" gives our folder and not the picture of Breeze. And with
"audio-x-generic", the speaker "audio-volume-muted" gives a page of music. So each
such name that a set does not have gets a link to the first theme below it that has it.
"""
import os
import re
import tomllib
from dataclasses import dataclass
from fnmatch import fnmatchcase
from functools import cached_property
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
SYSTEM = [Path(d) for d in (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")]
# The sets of the user are first, so a user can replace a list of ours.
SET_FOLDERS = [DATA / "winlike/icons", HERE / "sets"]
CONTEXTS = {
    "places": "Places", "devices": "Devices", "mimetypes": "MimeTypes", "apps": "Applications", "actions": "Actions",
    "status": "Status", "emblems": "Emblems", "preferences": "Applications",
}
# Which names a program asks for with no picture in Breeze.
NOT_IN_BREEZE = {"font-x-generic", "folder-saved-search"}


class SetError(Exception):
    """The text is for the user."""


def installed(theme: str) -> Path | None:
    return next((d / "icons" / theme for d in [DATA, *SYSTEM] if (d / "icons" / theme / "index.theme").exists()), None)


@dataclass
class IconSet:
    name: str
    folders: list[Path]  # where its list and its pictures can be

    @cached_property
    def entries(self) -> dict:
        path = next(f / "list.toml" for f in self.folders if (f / "list.toml").exists())
        try:
            entries = tomllib.loads(path.read_text())
        except tomllib.TOMLDecodeError as e:
            raise SetError(f"{path}: {e}") from e
        about = entries.get("set", {})
        if "theme" not in about or "title" not in about:
            raise SetError(f"{path}: [set] needs a title and a theme")
        return entries

    @property
    def title(self) -> str:
        return self.entries["set"]["title"]

    @property
    def theme(self) -> str:
        return self.entries["set"]["theme"]

    @cached_property
    def groups(self) -> dict[str, dict]:
        """The lines for each context. [logos.*] counts only with logos = true."""
        groups = {c: dict(lines) for c, lines in self.entries.items() if c not in ("set", "logos")}
        if self.entries["set"].get("logos", False):
            for context, lines in self.entries.get("logos", {}).items():
                groups.setdefault(context, {}).update(lines)
        for context in groups:
            if context not in CONTEXTS:
                raise SetError(f"set {self.name}: the list has the unknown group [{context}]")
        return groups

    @property
    def sources(self) -> set[str]:
        """The names of all pictures in the list, also those that logos = false does not use."""
        lines = [v for c, v in self.entries.items() if c not in ("set", "logos")] + list(self.entries.get("logos", {}).values())
        values = [s for of_context in lines for s in of_context.values()]
        return {p for s in values for p in (s if isinstance(s, list) else [s])} - {"kde", "app"}

    @property
    def parent(self) -> "IconSet | None":
        name = self.entries["set"].get("parent")
        return find(name) if name else None

    @cached_property
    def chain(self) -> list["IconSet"]:
        """This set, then the sets that give the names it does not have."""
        chain = [self]
        while (parent := chain[-1].parent) is not None:
            if parent.name in [s.name for s in chain]:
                raise SetError(f"set {self.name}: its parents make a circle at {parent.name}")
            chain.append(parent)
        return chain

    @cached_property
    def pictures(self) -> dict[str, dict[str, Path]]:
        """For each picture: the file for each size. "scalable" is a drawing for all the others."""
        found: dict[str, dict[str, Path]] = {}
        for folder in reversed(self.folders):
            for path in sorted((folder / "pictures").glob("*.*")):
                if path.suffix not in (".svg", ".png"):
                    continue
                name, dash, size = path.stem.rpartition("-")
                # "imageres.dll,-3.svg" is a name with a minus, and not a size.
                sized = dash and size.isdigit() and not name.endswith(",")
                found.setdefault(name if sized else path.stem, {})[size if sized else "scalable"] = path
        return found

    @cached_property
    def absent(self) -> set[str]:
        """The pictures that this computer cannot have. The program that takes them writes this."""
        files = [f / "pictures/absent.txt" for f in self.folders]
        return {line for f in files if f.exists() for line in f.read_text().splitlines()}

    @property
    def ready(self) -> bool:
        return not self.groups or bool(self.pictures)


def all_sets() -> list[IconSet]:
    names = {p.parent.name for folder in SET_FOLDERS for p in folder.glob("*/list.toml")}
    return [find(n) for n in sorted(names)]


def find(name: str) -> IconSet:
    folders = [f / name for f in SET_FOLDERS]
    if "/" in name or not any((f / "list.toml").exists() for f in folders):
        raise SetError(f"there is no set '{name}'. See: winlike-icons list")
    return IconSet(name, folders)


def groups_of(theme: Path) -> dict[str, str]:
    parts = re.split(r"^\[(.+)\]$", (theme / "index.theme").read_text(), flags=re.M)
    groups = dict(zip(parts[1::2], parts[2::2]))
    return {g: t.strip() for g, t in groups.items() if "@" not in g and (theme / g).is_dir()}


def icons_of(theme: Path) -> dict[str, list[Path]]:
    return {g: sorted(p for p in (theme / g).iterdir() if p.suffix in (".svg", ".png")) for g in groups_of(theme)}


def names_for(pattern: str, known: set[str]) -> list[str]:
    if "*" not in pattern:
        return [pattern]
    line_drawings = pattern.endswith("-symbolic")
    return [n for n in known if fnmatchcase(n, pattern) and n.endswith("-symbolic") == line_drawings]


def hides(name: str, ours: set[str]) -> bool:
    """True if KDE would take one of our icons for this name of a parent."""
    words = name.split("-")
    shorter = {"-".join(words[:i]) for i in range(1, len(words))}
    if words[-1] == "symbolic":
        shorter |= {f"{s}-symbolic" for s in shorter}
    return not ours.isdisjoint(shorter | {f"{words[0]}-x-generic"})


def choose(icons: IconSet, below: list[Path]) -> dict[str, dict[str, object]]:
    """The source for each name. An exact name wins, then the longer pattern."""
    context_names: dict[str, set[str]] = {}
    for theme in below:
        for group, paths in icons_of(theme).items():
            context_names.setdefault(group.split("/")[0], set()).update(p.stem for p in paths)
    result = {}
    for context, lines in icons.groups.items():
        chosen: dict[str, tuple[tuple[bool, int], object]] = {}
        for pattern, source in lines.items():
            rank = ("*" not in pattern, len(pattern))
            for name in names_for(pattern, context_names.get(context, set()) | NOT_IN_BREEZE):
                if name not in chosen or chosen[name][0] < rank:
                    chosen[name] = (rank, source)
        result[context] = {n: s for n, (_, s) in chosen.items() if s not in ("kde", "app")}
    return result


def files_for(icons: IconSet, source: object) -> dict[str, Path]:
    """The file for each size of one line of the list."""
    large, small = source if isinstance(source, list) else (source, source)
    for picture in (large, small):
        if picture not in icons.pictures and picture not in icons.absent:
            raise SetError(f"set {icons.name}: the list has the picture '{picture}', but there is no file for it in pictures/")
    if large not in icons.pictures or small not in icons.pictures:
        return {}
    files = dict(icons.pictures[large])
    first = icons.pictures[small]
    files["16"] = first.get("16") or first.get("scalable") or files.get("16") or next(iter(first.values()))
    return files


def index_of(icons: IconSet, parents: list[str], groups: dict[str, str]) -> str:
    return (
        f"[Icon Theme]\nName={icons.theme}\nComment={icons.title}\nInherits={','.join(parents)}\nExample=folder\n"
        f"FollowsColorScheme=true\nDirectories={','.join(groups)}\n" + "".join(f"\n[{g}]\n{t}\n" for g, t in groups.items())
    )


def contents(icons: IconSet) -> dict[str, bytes | Path]:
    """All files of the theme: the bytes of a picture, or the target of a link."""
    below = []
    for s in icons.chain[1:]:
        folder = installed(s.theme)
        if folder is None:
            raise SetError(f"set {icons.name}: the theme '{s.theme}' of its parent {s.name} is not installed")
        below.append(folder)
    wanted: dict[str, bytes | Path] = {}
    ours: set[str] = set()
    used: dict[str, set[str]] = {}
    for context, names in choose(icons, below).items():
        for name, source in names.items():
            for size, path in files_for(icons, source).items():
                wanted[f"{context}/{size}/{name}{path.suffix}"] = path.read_bytes()
                used.setdefault(context, set()).add(size)
                ours.add(name)
    groups = {}
    sizes = sorted({int(s) for all_ in used.values() for s in all_ if s != "scalable"})
    for context, of_context in used.items():
        for i, size in enumerate(sizes):
            if str(size) not in of_context:
                continue
            # KDE makes a larger picture smaller, never a smaller one larger.
            last = i == len(sizes) - 1
            fit = f"MinSize={sizes[i - 1] + 1}\nMaxSize={1024 if last else size}\nType=Scalable" if i else "Type=Fixed"
            groups[f"{context}/{size}"] = f"Size={size}\nContext={CONTEXTS[context]}\n{fit}"
        if "scalable" in of_context:
            groups[f"{context}/scalable"] = f"Size=48\nContext={CONTEXTS[context]}\nMinSize=17\nMaxSize=1024\nType=Scalable"

    done = set(ours)
    for theme in below:
        metadata = groups_of(theme)
        here = set()
        for group, paths in icons_of(theme).items():
            # One folder for each size, because KDE looks into each folder of the theme.
            about = re.sub(r"^Context=.*\n?", "", metadata[group], flags=re.M).strip()
            context, _, size = group.rpartition("/")
            link = f"from-{theme.name}/{size}"
            if groups.get(link, about) != about:
                link += "-" + context.replace("/", "-")
            for path in paths:
                here.add(path.stem)
                if path.stem in done or not hides(path.stem, ours):
                    continue
                # The same name in two groups: the first one, as KDE does it.
                wanted.setdefault(f"{link}/{path.name}", path)
                groups[link] = about
        done |= here
    wanted["index.theme"] = index_of(icons, [t.name for t in below], groups).encode()
    return wanted


def build(icons: IconSet, dest: Path) -> int:
    """Makes the theme in dest, and gives the number of files that changed."""
    wanted = contents(icons)  # all errors come from here, before the first change
    changed = 0
    for path in list(dest.rglob("*")) if dest.exists() else []:
        if (path.is_symlink() or path.is_file()) and str(path.relative_to(dest)) not in wanted:
            path.unlink()  # from an older version of the theme
            changed += 1
    for name, what in wanted.items():
        path = dest / name
        if isinstance(what, Path):
            same = path.is_symlink() and path.readlink() == what
        else:
            same = path.is_file() and not path.is_symlink() and path.read_bytes() == what
        if same:
            continue
        changed += 1
        path.parent.mkdir(parents=True, exist_ok=True)
        path.unlink(missing_ok=True)
        if isinstance(what, Path):
            path.symlink_to(what)
        else:
            path.write_bytes(what)
    return changed
