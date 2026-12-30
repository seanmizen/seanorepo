#!/usr/bin/env python3
"""Takes the pictures of the set "windows" out of a Windows installation that you have.

Where: on Linux or in WSL. It only reads the Windows files.
Needs: sudo apt install python3-pefile python3-fonttools python3-pil
Usage: windows-pictures.py SOURCE... [--to FOLDER]

A SOURCE is the folder Windows itself (in WSL: /mnt/c/Windows), or the folder that
windows-files.ps1 made. With two, the first one that has a picture gives it.

The pictures belong to Microsoft. They stay on your computer: this program does not
write into a git repository, and it puts a mark in each file. scripts/picture-check.py
finds the mark, and stops a commit or a package.

What a picture in list.toml means:
  imageres.dll,-3          the icon with the number 3 in that file, in all its sizes
  cmd.exe,IDI_APPICON     the same, for an icon with a name
  pnidui.dll,-3048,line    the same, for a white icon: it gets the colour of the text
  imageres.dll,-163,mark   the same, for a mark on other icons: without its empty border
  segmdl2.ttf,e72c         a character of that font, in the colour of the text
  aero.msstyles,1659-1665  the pictures with these numbers, one for each size
  ext,docx   item,edge     what Windows shows for this file type or program. Only
                           windows-files.ps1 can ask for these
  A or B                   B, if the source does not have A
"""
import argparse
import io
import struct
import sys
from itertools import groupby
from pathlib import Path

sys.dont_write_bytecode = True
import theme  # noqa: E402

try:
    import pefile
    from fontTools.pens.svgPathPen import SVGPathPen
    from fontTools.pens.transformPen import TransformPen
    from fontTools.ttLib import TTFont
    from PIL import Image, PngImagePlugin
except ImportError as e:
    sys.exit(f"windows-pictures.py: {e.name} is missing. Run: sudo apt install python3-pefile python3-fonttools python3-pil")

# In two parts, so that this file does not have the mark itself.
MARK = "winlike-not-ours:" + " do not commit or publish"
SIZES = (16, 24, 32, 48, 64, 256)
RT_ICON, RT_GROUP_ICON = 3, 14
COLOUR = '<style id="current-color-scheme" type="text/css">.ColorScheme-Text{color:#232629;}</style>'


def inside(folder: Path, *names: str) -> Path | None:
    """folder/names, where Windows does not look at capital letters, but Linux does."""
    for name in names:
        try:
            folder = next(p for p in folder.iterdir() if p.name.lower() == name.lower())
        except (StopIteration, OSError):
            return None
    return folder


def png(image: Image.Image) -> bytes:
    mark = PngImagePlugin.PngInfo()
    mark.add_text("Comment", MARK)
    out = io.BytesIO()
    image.save(out, "PNG", pnginfo=mark, optimize=True)
    return out.getvalue()


def svg(size: int, body: str) -> bytes:
    text = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {size} {size}" width="16" height="16"><!-- {MARK} -->{COLOUR}{body}</svg>'
    return text.encode()


def cropped(images: dict[int, Image.Image]) -> dict[int, Image.Image]:
    """Only the mark, in the middle. Windows puts it in a corner of an empty picture, and KDE does that itself."""
    marks = sorted((i.crop(i.getbbox()) for i in images.values() if i.getbbox()), key=lambda i: max(i.size))
    found = {}
    for size in SIZES:
        fits = [m for m in marks if max(m.size) <= size]
        if fits and (not found or max(fits[-1].size) > size // 2):
            found[size] = Image.new("RGBA", (size, size))
            found[size].paste(fits[-1], ((size - fits[-1].width) // 2, (size - fits[-1].height) // 2))
    return found


def lines(image: Image.Image) -> bytes:
    """A drawing with the same pixels. White and grey get the colour of the text, others stay.

    White inside a colour stays too: the cross in a red circle.
    """
    pixels = [[image.getpixel((x, y)) for x in range(image.width)] for y in range(image.height)]
    coloured = [[a > 0 and max(r, g, b) - min(r, g, b) >= 16 for r, g, b, a in row] for row in pixels]
    columns = list(zip(*coloured))

    def inside_colour(x: int, y: int) -> bool:
        row, column = coloured[y], columns[x]
        return any(row[:x]) and any(row[x + 1 :]) and any(column[:y]) and any(column[y + 1 :])

    def paint(x: int, y: int) -> str | None:
        r, g, b, a = pixels[y][x]
        if not a:
            return None
        text = not coloured[y][x] and not inside_colour(x, y)
        opacity = a / 255 * (max(r, g, b) / 255 if text else 1)
        return f'fill="{"currentColor" if text else f"#{r:02x}{g:02x}{b:02x}"}" fill-opacity="{opacity:.3f}"'

    body = []
    for y in range(image.height):
        for colour, run in groupby(range(image.width), lambda x: paint(x, y)):
            if colour:
                run = list(run)
                body.append(f'<path {colour} d="M{run[0]} {y}h{len(run)}v1h-{len(run)}z"/>')
    return svg(image.width, f'<g class="ColorScheme-Text">{"".join(body)}</g>')


class Source:
    def __init__(self, folder: Path):
        self.folder = folder
        self.files: dict[str, pefile.PE | TTFont | None] = {}

    def open(self, name: str):
        if name not in self.files:
            # Windows 10 has the icons of a .dll in SystemResources, since 2019.
            places = [("SystemResources", f"{name}.mun"), ("System32", name), ("Fonts", name), ("Resources", "Themes", "aero", name), (name,)]
            self.files[name] = None
            for path in filter(None, (inside(self.folder, *p) for p in places)):
                if name.endswith(".ttf"):
                    self.files[name] = TTFont(path)
                    break
                pe = pefile.PE(str(path), fast_load=True)
                pe.parse_data_directories([pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_RESOURCE"]])
                if self.resources(pe, RT_GROUP_ICON) or self.resources(pe, "IMAGE"):
                    self.files[name] = pe
                    break
        return self.files[name]

    @staticmethod
    def resources(pe: pefile.PE, kind: int | str) -> dict:
        root = getattr(pe, "DIRECTORY_ENTRY_RESOURCE", None)
        entries = next((e.directory.entries for e in root.entries if kind in (e.id, str(e.name))), []) if root else []
        return {e.id or str(e.name): e.directory.entries[0].data.struct for e in entries}

    def icon(self, name: str, group_name: int | str) -> dict[int, Image.Image]:
        pe = self.open(name)
        group = self.resources(pe, RT_GROUP_ICON).get(group_name) if pe else None
        if group is None:
            return {}
        data = pe.get_data(group.OffsetToData, group.Size)
        # For each size, the picture with the most colours.
        best: dict[int, tuple] = {}
        for i in range(struct.unpack_from("<H", data, 4)[0]):
            entry = struct.unpack_from("<BBBBHHIH", data, 6 + 14 * i)
            size = entry[0] or 256
            if size not in best or entry[5] > best[size][5]:
                best[size] = entry
        icons = self.resources(pe, RT_ICON)
        found = {}
        for size, entry in best.items():
            if entry[7] not in icons:
                continue
            where = icons[entry[7]]
            head = struct.pack("<HHHBBBBHHII", 0, 1, 1, *entry[:6], where.Size, 22)
            found[size] = Image.open(io.BytesIO(head + pe.get_data(where.OffsetToData, where.Size))).convert("RGBA")
        return found

    def images(self, name: str, first: int, last: int) -> dict[int, Image.Image]:
        pe = self.open(name)
        all_ = self.resources(pe, "IMAGE") if pe else {}
        parts = [all_[n] for n in range(first, last + 1) if n in all_]
        found = [Image.open(io.BytesIO(pe.get_data(p.OffsetToData, p.Size))).convert("RGBA") for p in parts]
        return {i.width: i for i in found}

    def character(self, name: str, code: str) -> dict[str, bytes]:
        font = self.open(name)
        glyph = font.getBestCmap().get(int(code, 16)) if font else None
        if glyph is None:
            return {}
        shapes, em = font.getGlyphSet(), font["head"].unitsPerEm
        pen = SVGPathPen(shapes)
        shapes[glyph].draw(TransformPen(pen, (1, 0, 0, -1, 0, font["hhea"].ascent)))
        return {".svg": svg(em, f'<path class="ColorScheme-Text" fill="currentColor" d="{pen.getCommands()}"/>')}

    def asked(self, folder: str, name: str) -> dict[str, bytes]:
        paths = {s: inside(self.folder, folder, f"{name}-{s}.png") for s in SIZES}
        return {f"-{s}.png": png(Image.open(p).convert("RGBA")) for s, p in paths.items() if p}

    def picture(self, text: str) -> dict[str, bytes]:
        """The end of the file name and the bytes, for each size that Windows has."""
        file, what, *how = text.split(",")
        if file in ("ext", "item"):
            return self.asked(file, what)
        if file.endswith(".ttf"):
            return self.character(file, what)
        if file.endswith(".msstyles"):
            images = self.images(file, *map(int, what.split("-")))
        else:
            images = self.icon(file, -int(what) if what.startswith("-") else what)
        line = "line" in how
        if "mark" in how:
            images = cropped(images)
        elif 20 in images:  # KDE uses 22 px, and Windows 20. A border keeps each pixel sharp.
            images[22] = Image.new("RGBA", (22, 22))
            images[22].paste(images[20], (1, 1))
        wanted = {s: i for s, i in images.items() if s in (*SIZES, 22) and (s < 256 or not line)}
        # A file with only strange sizes, such as 40 px.
        wanted = wanted or images
        return {f"-{s}.svg": lines(i) for s, i in wanted.items()} if line else {f"-{s}.png": png(i) for s, i in wanted.items()}


def main() -> None:
    args = argparse.ArgumentParser(description="Takes the pictures of the set windows out of a Windows installation.")
    args.add_argument("source", type=Path, nargs="+", help="the folder Windows, or the folder that windows-files.ps1 made")
    args.add_argument("--to", type=Path, default=theme.DATA / "winlike/icons/windows", help="the folder for the set (default: %(default)s)")
    options = args.parse_args()
    for folder in options.source:
        if not folder.is_dir():
            sys.exit(f"windows-pictures.py: there is no folder {folder}")
    dest = options.to.resolve() / "pictures"
    if any((p / ".git").exists() for p in dest.parents):
        sys.exit("windows-pictures.py: the pictures belong to Microsoft, and --to is in a git repository. Choose a different folder")

    sources = [Source(s) for s in options.source]
    wanted: dict[str, bytes] = {}
    absent = []
    names = sorted(theme.find("windows").sources)
    for name in names:
        tries = (s.picture(one) for one in name.split(" or ") for s in sources)
        found = next(filter(None, tries), {})
        wanted |= {name + end: data for end, data in found.items()}
        if not found:
            absent.append(name)
    if len(absent) == len(names):
        sys.exit("windows-pictures.py: no picture found. Is the source a folder of Windows 10?")
    wanted["absent.txt"] = "".join(f"{n}\n" for n in absent).encode()

    dest.mkdir(parents=True, exist_ok=True)
    changed = 0
    for path in dest.iterdir():
        if path.name not in wanted and path.suffix in (".png", ".svg"):
            path.unlink()  # from an older list
            changed += 1
    for name, data in wanted.items():
        path = dest / name
        if not path.exists() or path.read_bytes() != data:
            path.write_bytes(data)
            changed += 1
    print(f"{len(names) - len(absent)} of {len(names)} pictures, {changed} files changed in {dest}")
    if absent:
        print("Not in this source, so the parent gives them: " + ", ".join(absent))


if __name__ == "__main__":
    main()
