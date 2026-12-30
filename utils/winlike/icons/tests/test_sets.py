#!/usr/bin/env python3
"""Tests the builder of the icon sets, the command and the check of pictures.

KDE itself looks for the icons: ICONS_OF is the program icons-of of this folder.
The set "windows" gets grey squares here. No picture of Microsoft is necessary.
Usage: ctest, or: ICONS_OF=build/icons-of python3 test_sets.py
"""
import importlib.util
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ICONS = Path(__file__).resolve().parents[1]
BREEZE = Path("/usr/share/icons/breeze")
SVG = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M1 1h9v9H1z"/></svg>'


def png(size: int) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = (b"\0" + b"\x80" * size) * size
    head = struct.pack(">IIBBBBB", size, size, 8, 0, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


class Sets(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.home = Path(folder.name)
        self.sets = self.home / "data/winlike/icons"
        self.env = os.environ | {
            "HOME": str(self.home), "XDG_DATA_HOME": str(self.home / "data"), "XDG_CONFIG_HOME": str(self.home / "config"),
            "XDG_STATE_HOME": str(self.home / "state"), "XDG_CACHE_HOME": str(self.home / "cache"),
            "XDG_DATA_DIRS": "/usr/share", "QT_QPA_PLATFORM": "offscreen", "DBUS_SESSION_BUS_ADDRESS": "unix:path=/nonexistent",
        }
        (self.home / "config").mkdir()

    def run_(self, *args: str, code: int = 0) -> str:
        done = subprocess.run([sys.executable, str(ICONS / "winlike-icons"), *args], env=self.env, capture_output=True, text=True)
        self.assertEqual(done.returncode, code, done.stdout + done.stderr)
        return done.stdout + done.stderr

    def add_set(self, name: str, text: str, *pictures: str) -> None:
        folder = self.sets / name / "pictures"
        folder.mkdir(parents=True)
        (folder.parent / "list.toml").write_text(text)
        for p in pictures:
            (folder / f"{p}.svg").write_text(SVG)

    def add_windows(self, logos: bool = True) -> None:
        """The real list, with squares in place of the pictures. One is absent, as on an old Windows."""
        text = (ICONS / "sets/windows/list.toml").read_text()
        self.add_set("windows", text.replace("logos = true\n", f"logos = {str(logos).lower()}\n"))
        spec = importlib.util.spec_from_file_location("theme", ICONS / "theme.py")
        theme = importlib.util.module_from_spec(spec)
        sys.modules["theme"] = theme
        spec.loader.exec_module(theme)
        squares = {s: png(s) for s in (16, 32, 48, 256)}
        for name in theme.IconSet("windows", [self.sets / "windows"]).sources:
            folder = self.sets / "windows/pictures"
            if name == "imageres.dll,-51":
                (folder / "absent.txt").write_text(name + "\n")
            elif ".ttf," in name:
                (folder / f"{name}.svg").write_text(SVG)
            else:
                for size, data in squares.items():
                    (folder / f"{name}-{size}.png").write_bytes(data)

    def theme(self, name: str) -> Path:
        return self.home / "data/icons" / name

    def found(self, theme: str, names: list[str], sizes: str = "16,22,32,48,128") -> dict[tuple[str, int], Path]:
        """The file that KDE takes, for each name and size."""
        done = subprocess.run([os.environ["ICONS_OF"], theme, sizes, *names], env=self.env, capture_output=True, text=True, check=True)
        lines = [line.split("\t") for line in done.stdout.splitlines()]
        return {(name, int(size)): Path(path) for name, size, path in lines}

    def found_fast(self, theme: str, names: list[str]) -> dict[tuple[str, int], Path]:
        """One size, in four programs together."""
        with ThreadPoolExecutor() as pool:
            results = pool.map(lambda i: self.found(theme, names[i::4], "22"), range(4))
        return {k: p for result in results for k, p in result.items()}

    def test_every_set_is_whole(self):
        self.add_windows()
        self.run_("build")
        # A few files of Breeze have a wrong name, and KDE does not find them in Breeze.
        names = sorted({p.stem for p in BREEZE.glob("*/*/*.svg")})
        names = [n for (n, _), path in self.found_fast("breeze", names).items() if path.stem == n]
        self.assertGreater(len(names), 5000)
        for theme in ("winlike", "winlike-windows"):
            with self.subTest(theme):
                links = [p for p in self.theme(theme).rglob("*") if p.is_symlink()]
                self.assertGreater(len(links), 100)
                self.assertEqual([p for p in links if not p.exists()], [])
                # No name of KDE gets the picture of a shorter name. "folder-new" and the
                # speaker "audio-volume-muted" are only the two that a person saw.
                wrong = {k: p for k, p in self.found_fast(theme, names).items() if p.stem != k[0]}
                self.assertEqual(wrong, {})

    def test_the_speaker_and_new_folder(self):
        self.add_windows()
        self.run_("build")
        for theme in ("breeze", "winlike", "winlike-windows"):
            for (name, size), path in self.found(theme, ["audio-volume-muted", "folder-new", "folder-new-symbolic"]).items():
                with self.subTest(theme, name=name, size=size):
                    self.assertEqual(path.stem, name)
                    self.assertIn(path.resolve().parts[-3], ("status", "actions"))

    def test_second_run_changes_nothing(self):
        self.add_windows()
        self.assertIn("winlike-windows", self.run_("build"))
        before = {p: p.lstat().st_mtime_ns for p in self.theme("").rglob("*")}
        self.assertEqual(self.run_("build"), "")
        self.assertEqual({p: p.lstat().st_mtime_ns for p in self.theme("").rglob("*")}, before)

    def test_a_changed_list_removes_the_old_files(self):
        text = '[set]\ntitle = "A"\ntheme = "a"\nparent = "kde"\n[places]\nfolder = "one"\n'
        self.add_set("a", text + 'user-home = "one"\n', "one")
        self.run_("build", "a")
        self.assertTrue((self.theme("a") / "places/16/user-home.svg").exists())
        (self.sets / "a/list.toml").write_text(text)
        self.run_("build", "a")
        self.assertFalse((self.theme("a") / "places/16/user-home.svg").exists())
        self.assertTrue((self.theme("a") / "places/16/folder.svg").exists())

    def test_a_missing_picture_is_an_error(self):
        self.add_set("a", '[set]\ntitle = "A"\ntheme = "a"\nparent = "kde"\n[places]\nfolder = "one"\nuser-home = "two"\n', "one")
        self.assertIn("picture 'two'", self.run_("use", "a", code=1))
        self.assertFalse(self.theme("a").exists())

    def test_order_of_the_parents(self):
        self.add_set("a", '[set]\ntitle = "A"\ntheme = "a"\nparent = "b"\n[places]\nfolder = "one"\n', "one")
        self.add_set("b", '[set]\ntitle = "B"\ntheme = "b"\nparent = "kde"\n[places]\nfolder = "two"\nuser-home = "two"\n[actions]\nfolder-new = "two"\n', "two")
        self.run_("build", "a")  # the parent too
        paths = self.found("a", ["folder", "user-home", "folder-new", "folder-open", "user-trash"])
        themes = {name: path.relative_to(self.theme("")).parts[:2] if self.theme("") in path.parents else ("breeze",) for (name, _), path in paths.items()}
        self.assertEqual(themes["folder"], ("a", "places"))
        self.assertEqual(themes["user-home"], ("b", "places"))
        self.assertEqual(themes["folder-new"], ("a", "from-b"))
        self.assertEqual(themes["folder-open"][1], "from-b")  # b has a link to Breeze for it
        self.assertEqual(themes["user-trash"], ("breeze",))
        index = (self.theme("a") / "index.theme").read_text()
        self.assertIn("\nInherits=b,breeze\n", index)

    def test_absent_in_this_windows(self):
        self.add_windows()
        self.run_("build")
        # Our set has a picture for "print", and Breeze has the printer.
        paths = self.found("winlike-windows", ["document-print", "printer"])
        self.assertIn("winlike", paths["document-print", 32].parts)
        self.assertTrue(str(paths["printer", 32]).find("breeze") > 0)

    def test_logos_switch(self):
        for logos in (False, True):
            with self.subTest(logos=logos):
                shutil.rmtree(self.sets, ignore_errors=True)
                self.add_windows(logos)
                self.run_("build")
                path = self.found("winlike-windows", ["start-here-kde"])["start-here-kde", 48]
                self.assertEqual("from-winlike" in path.parts or "winlike" in path.parts, not logos)
                self.assertEqual((self.theme("winlike-windows") / "apps/16/ark.png").exists(), logos)
                for name in ("firefox-esr", "com.mitchellh.ghostty"):
                    self.assertEqual(list(self.theme("winlike-windows").rglob(f"{name}.*")), [])

    def test_sizes(self):
        self.add_windows()
        self.run_("build")
        paths = self.found("winlike-windows", ["folder"])
        # KDE makes the next larger picture smaller. It never makes a small one larger.
        self.assertEqual({size: p.parent.name for (_, size), p in paths.items()}, {16: "16", 22: "32", 32: "32", 48: "48", 128: "256"})

    def test_wrong_lists(self):
        head = '[set]\ntitle = "A"\ntheme = "a"\n'
        for text, says in (
            (head + 'parent = "a"\n[places]\nfolder = "one"\n', "circle"),
            (head + 'parent = "kde"\n[place]\nfolder = "one"\n', "unknown group [place]"),
            (head + 'parent = "nobody"\n[places]\nfolder = "one"\n', "there is no set 'nobody'"),
            ('[places]\nfolder = "one"\n', "needs a title and a theme"),
            ("folder = \n", "list.toml"),
        ):
            with self.subTest(says):
                shutil.rmtree(self.sets, ignore_errors=True)
                self.add_set("a", text, "one")
                error = self.run_("build", "a", code=1)
                self.assertIn(says, error)
                self.assertNotIn("Traceback", error)

    @unittest.skipUnless(shutil.which("kreadconfig6"), "needs kreadconfig6")
    def test_command(self):
        self.assertIn("* kde ", self.run_("list"))
        self.assertIn("no pictures yet", self.run_("list"))
        self.assertIn("windows-pictures.py", self.run_("use", "windows", code=1))
        self.assertEqual(self.run_("current"), "kde\n")
        # setup.sh does this on each run.
        self.run_("use", "winlike", "--once")
        self.assertEqual(self.run_("current"), "winlike\n")
        # A set that is only a folder, with a theme that is there already.
        self.add_set("dark", '[set]\ntitle = "Breeze for dark"\ntheme = "breeze-dark"\n')
        for choice in ("dark", "kde"):
            self.run_("use", choice)
            self.assertEqual(self.run_("use", "winlike", "--once"), "")
            self.assertEqual(self.run_("current"), f"{choice}\n")
        self.assertIn("there is no set '../x'", self.run_("use", "../x", code=1))

    @unittest.skipUnless(shutil.which("kreadconfig6"), "needs kreadconfig6")
    def test_a_choice_in_system_settings_stays(self):
        (self.home / "config/kdeglobals").write_text("[Icons]\nTheme=breeze-dark\n")
        self.assertEqual(self.run_("use", "winlike", "--once"), "")
        self.assertEqual(self.run_("current"), "breeze-dark\n")


class PictureCheck(unittest.TestCase):
    CHECK = ICONS.parent / "scripts/picture-check.py"

    def check(self, files: dict[str, bytes]) -> tuple[int, str]:
        with tempfile.TemporaryDirectory() as folder:
            for name, data in files.items():
                (Path(folder) / name).write_bytes(data)
            done = subprocess.run([sys.executable, str(self.CHECK), folder], capture_output=True, text=True)
            return done.returncode, done.stderr

    def test_check(self):
        self.assertEqual(self.check({"a.svg": SVG.encode()}), (0, ""))
        for name, data in {
            "a.png": png(16), "a.svg": png(16), "b.txt": b"MZ\x90", "c": b"\0\0\1\0", "f.ttf": b"\0\1\0\0",
            "d.svg": SVG.replace("<path", '<image href="data:image/png;base64,AA"/><path').encode(),
            "e.svg": SVG.replace("<path", "<!-- " + "winlike-not-ours:" + " do not commit or publish --><path").encode(),
        }.items():
            with self.subTest(name):
                code, error = self.check({name: data})
                self.assertEqual(code, 1)
                self.assertIn(name, error)


class WindowsPictures(unittest.TestCase):
    """With a picture and a font that this test makes."""

    def setUp(self):
        for module in ("pefile", "fontTools", "PIL"):
            if importlib.util.find_spec(module) is None:
                self.skipTest(f"needs {module}")
        sys.path.insert(0, str(ICONS))
        self.addCleanup(sys.path.remove, str(ICONS))
        spec = importlib.util.spec_from_file_location("windows_pictures", ICONS / "windows-pictures.py")
        self.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.module)

    def test_white_lines_get_the_colour_of_the_text(self):
        from PIL import Image

        image = Image.new("RGBA", (5, 3))
        image.putpixel((0, 0), (255, 255, 255, 255))
        for x in range(1, 4):
            for y in range(3):
                image.putpixel((x, y), (200, 0, 0, 255))
        image.putpixel((2, 1), (255, 255, 255, 255))  # a white cross in a red circle
        text = self.module.lines(image).decode()
        self.assertEqual(text.count('fill="currentColor"'), 1)
        self.assertEqual(text.count('fill="#ffffff"'), 1)
        self.assertIn(self.module.MARK, text)

    def test_a_mark_loses_its_border(self):
        from PIL import Image

        image = Image.new("RGBA", (48, 48))
        image.paste((0, 0, 255, 255), (2, 30, 16, 44))
        found = self.module.cropped({48: image})
        self.assertEqual({s: i.getbbox() for s, i in found.items()}, {16: (1, 1, 15, 15), 24: (5, 5, 19, 19)})

    def test_font(self):
        from fontTools.fontBuilder import FontBuilder
        from fontTools.pens.ttGlyphPen import TTGlyphPen

        pen = TTGlyphPen(None)
        for i, point in enumerate(((0, 0), (0, 1000), (1000, 1000))):
            pen.lineTo(point) if i else pen.moveTo(point)
        pen.closePath()
        font = FontBuilder(1000, isTTF=True)
        font.setupGlyphOrder([".notdef", "one"])
        font.setupCharacterMap({0xE001: "one"})
        font.setupGlyf({".notdef": TTGlyphPen(None).glyph(), "one": pen.glyph()})
        font.setupHorizontalMetrics({".notdef": (1000, 0), "one": (1000, 0)})
        font.setupHorizontalHeader(ascent=1000, descent=0)
        font.setupPost()
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "Fonts").mkdir()
            font.save(Path(folder) / "Fonts/Test.TTF")  # Windows does not look at capital letters
            source = self.module.Source(Path(folder))
            self.assertIn(b'd="M0', source.picture("test.ttf,e001")[".svg"])
            self.assertEqual(source.picture("test.ttf,e002"), {})
            self.assertEqual(source.picture("nothing.dll,-3"), {})

    def test_never_into_a_repository(self):
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / ".git").mkdir()
            command = [sys.executable, str(ICONS / "windows-pictures.py"), folder, "--to", f"{folder}/a/b"]
            done = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(done.returncode, 1)
            self.assertIn("git repository", done.stderr)


if __name__ == "__main__":
    unittest.main()
