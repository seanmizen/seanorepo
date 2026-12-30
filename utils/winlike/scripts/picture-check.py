#!/usr/bin/env python3
"""Finds pictures and files of Microsoft before they go into git or into a package.

Where: in the repository. The pre-commit hook, the CI and debian/rules start it.
Usage: picture-check.py            the staged files
       picture-check.py --all      each file that git has
       picture-check.py FOLDER     each file in a folder, for example a package

It stops:
  1. a file with the mark that icons/windows-pictures.py puts in each picture.
     This is for the full repository.
  2. in utils/winlike: a picture of pixels, an icon, a font or a Windows program,
     by its content and not by its name. Our own pictures are drawings (.svg). The
     only exceptions are the pictures of our tests in docs/parity/.
  3. in utils/winlike: a drawing (.svg) with a picture of pixels in it, but not the
     title bar that decoration/make-theme.py makes.

Exit 0: nothing found. Exit 1: found. It gives the path, and never the content.
"""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
# In two parts, so that this file does not have the mark itself.
MARK = b"winlike-not-ours:" + b" do not commit or publish"
OURS = "utils/winlike/"
ALLOWED = "utils/winlike/docs/parity/"
# decoration/make-theme.py puts the pixels of our own title bar in these.
OUR_PIXELS = re.compile(r"utils/winlike/decoration/winlike-(dark|light)/decoration\.svg")
STARTS = {
    b"\x89PNG": "a PNG picture", b"\xff\xd8\xff": "a JPEG picture", b"GIF8": "a GIF picture", b"BM": "a BMP picture",
    b"\0\0\1\0": "an icon file or a font", b"\0\0\2\0": "a pointer file", b"RIFF": "a RIFF file (WebP or a moving pointer)",
    b"MZ": "a Windows program or library", b"OTTO": "a font", b"ttcf": "a font", b"wOFF": "a font", b"wOF2": "a font",
    b"II*\0": "a TIFF picture", b"MM\0*": "a TIFF picture", b"PK\3\4": "a zip file", b"\0\1\0\0": "a font",
    b"MSCF": "a cabinet file", b"\x1f\x8b": "a compressed file", b"7z\xbc\xaf": "an archive",
}


def problem(path: str, data: bytes) -> str | None:
    if MARK in data:
        return "it is a picture from Windows"
    if not path.startswith(OURS) or path.startswith(ALLOWED):
        return None
    kind = next((k for start, k in STARTS.items() if data.startswith(start)), None)
    if kind:
        return f"it is {kind}. Our pictures are drawings (.svg)"
    if path.endswith(".svg") and not OUR_PIXELS.fullmatch(path) and re.search(rb"<(\w+:)?image[\s>]|data:[a-z]+/|<(\w+:)?foreignObject", data):
        return "it is a drawing with a picture of pixels in it"
    return None


def git(*args: str) -> bytes:
    return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True).stdout


def of_git(everything: bool):
    # With --all, only the files with the mark and the files of winlike.
    if everything:
        names = git("grep", "--cached", "-l", "-z", "-a", "-F", "-e", MARK.decode(), "--", ".") if marked() else b""
        names += git("ls-files", "-z", "--", OURS)
    else:
        names = git("diff", "--cached", "--name-only", "--diff-filter=d", "-z")
    for name in sorted(set(filter(None, names.decode().split("\0")))):
        if git("ls-files", "-s", "--", name).startswith(b"160000"):
            continue  # a submodule
        yield name, git("show", f":{name}")


def marked() -> bool:
    return subprocess.run(["git", "-C", str(ROOT), "grep", "--cached", "-q", "-a", "-F", "-e", MARK.decode()]).returncode == 0


def main() -> int:
    args = sys.argv[1:]
    if args and args[0] != "--all":
        folder = Path(args[0])
        if not folder.is_dir():
            sys.exit(f"picture-check: there is no folder {folder}")
        # A package holds only our own work, so the rules of utils/winlike apply to all of it.
        files = ((OURS + str(p.relative_to(folder)), p.read_bytes()) for p in sorted(folder.rglob("*")) if p.is_file() and not p.is_symlink())
    else:
        files = of_git(bool(args))
    found = [(name, why) for name, data in files if (why := problem(name, data))]
    for name, why in found:
        print(f"picture-check: {name}: {why}", file=sys.stderr)
    if found:
        print("picture-check: pictures of Microsoft stay on your computer. Remove these files", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
