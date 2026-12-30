"""python3 -m unittest discover utils/winlike/fonts/tests. The font files here are empty: no test needs Segoe UI."""
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

PROGRAM = Path(__file__).resolve().parents[1] / "winlike-fonts"
# kdeglobals as a folder with one file for each key.
FAKE = {
    "kreadconfig6": 'f="$FAKE/$(echo "$4.$6")"; [ ! -f "$f" ] || cat "$f"',
    "kwriteconfig6": 'f="$FAKE/$5.$7"; if [ "$8" = --delete ]; then rm -f "$f"; else echo "$8" > "$f"; fi',
    "fc-cache": "true",
    "dbus-send": "true",
}


class Fonts(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.keys = self.home / "keys"
        tools = self.home / "bin"
        windows = self.home / "Windows/Fonts"
        for d in (self.keys, tools, windows):
            d.mkdir(parents=True)
        for name, text in FAKE.items():
            (tools / name).write_text(f"#!/bin/sh\n{text}\n")
            (tools / name).chmod(stat.S_IRWXU)
        (windows / "SegoeUI.ttf").write_text("x")
        (windows / "arial.ttf").write_text("x")
        keep = {k: v for k, v in os.environ.items() if not k.startswith("XDG_")}
        self.env = keep | {"HOME": str(self.home), "FAKE": str(self.keys), "PATH": f"{tools}:{os.environ['PATH']}"}
        self.fonts = self.home / ".local/share/fonts/winlike-windows"
        self.smooth = self.home / ".config/fontconfig/conf.d/50-winlike-segoe.conf"

    def run_it(self, *args, code=0):
        got = subprocess.run([str(PROGRAM), *args], env=self.env, capture_output=True, text=True)
        self.assertEqual(got.returncode, code, got.stderr)
        return got.stdout + got.stderr

    def test_takes_only_segoe(self):
        self.run_it("take", str(self.home / "Windows"))
        self.assertEqual([p.name for p in self.fonts.iterdir()], ["segoeui.ttf"])
        self.run_it("take", str(self.home / "Windows/Fonts"))

    def test_a_folder_without_it(self):
        self.assertIn("has no segoeui.ttf", self.run_it("take", str(self.home), code=1))
        self.assertFalse(self.fonts.exists())

    def test_never_into_git(self):
        (self.home / ".local/share/.git").mkdir(parents=True)
        self.assertIn("git repository", self.run_it("take", str(self.home / "Windows"), code=1))
        self.assertFalse(self.fonts.exists())

    def test_use_without_the_files_changes_nothing(self):
        self.assertIn("First run", self.run_it("use", "segoe", code=1))
        self.assertEqual(list(self.keys.iterdir()), [])
        self.assertFalse(self.smooth.exists())

    def test_there_and_back(self):
        (self.keys / "General.font").write_text("Mine,11\n")
        self.run_it("take", str(self.home / "Windows"))
        self.run_it("use", "segoe")
        self.run_it("use", "segoe")  # the second time must not forget the font from before
        self.assertEqual(self.run_it("current").strip(), "Segoe UI")
        self.assertEqual(len(list(self.keys.iterdir())), 5)
        self.assertTrue(self.smooth.exists())
        (self.keys / "WM.activeFont").write_text("Later,12\n")
        self.run_it("use", "default")
        self.assertEqual({p.name: p.read_text() for p in self.keys.iterdir()}, {"General.font": "Mine,11\n", "WM.activeFont": "Later,12\n"})
        self.assertFalse(self.smooth.exists())


if __name__ == "__main__":
    unittest.main()
