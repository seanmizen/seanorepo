#!/usr/bin/env python3
"""Makes the pictures in docs/parity/ from private captures.

uv run --with pillow --with numpy evidence.py CAPTURES OUT

CAPTURES has the folders windows, ours-before and ours-after. A capture shows
folder names, and this repository is public. So a picture here has only the
corners of a window, or the shadow with the inside of the window left empty.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

W, H, M, GAP = 1086, 633, 30, 12
captures, out = Path(sys.argv[1]), Path(sys.argv[2])
SETS = (("windows", "parity", 64, 64), ("ours-before", "ours", 200, 120), ("ours-after", "ours", 200, 120))


def load(folder, prefix, left, top, state):
    picture = Image.open(captures / folder / f"{prefix}-{state}.png").convert("RGB")
    return picture.crop((left - M, top - M, left + W + M, top + H + M))


def row(pictures):
    sheet = Image.new("RGB", (sum(p.width for p in pictures) + GAP * (len(pictures) - 1), pictures[0].height), "magenta")
    x = 0
    for p in pictures:
        sheet.paste(p, (x, 0))
        x += p.width + GAP
    return sheet


for state in ("dark-white-active", "dark-white-inactive", "light-white-active", "light-white-inactive"):
    windows, before, after = (load(*s, state) for s in SETS)
    # The lower right corner, 12 times larger. It has no text and no icon.
    box = (M + W - 8, M + H - 8, M + W + 24, M + H + 24)
    row([p.crop(box).resize((384, 384), Image.NEAREST) for p in (windows, before, after)]).save(out / f"corner-{state}.png", optimize=True)
    # The difference from Windows, 4 times brighter. Black is equal.
    maps = []
    for ours in (before, after):
        d = np.abs(np.asarray(windows).astype(int) - np.asarray(ours)).max(axis=2)
        d[M + 1:M + H - 1, M + 1:M + W - 1] = 0
        maps.append(Image.fromarray(np.minimum(255, d * 4).astype("uint8")).convert("RGB"))
    row(maps).save(out / f"difference-{state}.png", optimize=True)
