#!/usr/bin/env python3
"""Compares our window with Windows Explorer, pixel by pixel.

uv run --with pillow --with numpy compare.py WINDOWS_PNG OURS_PNG [DIFF_PNG]

WINDOWS_PNG comes from `capture-explorer.ps1 -Part parity`: the window is at
64, 64. OURS_PNG comes from capture-ours.sh: the window is at 200, 120.
"""
import sys

import numpy as np
from PIL import Image

W, H, M = 1086, 633, 40  # the window, and how much we compare around it


def cut(path, left, top):
    return np.asarray(Image.open(path).convert("RGB").crop((left - M, top - M, left + W + M, top + H + M))).astype(int)


windows, ours = cut(sys.argv[1], 64, 64), cut(sys.argv[2], 200, 120)
error = np.abs(windows - ours).max(axis=2)
area = np.zeros(error.shape, int)  # 0 shadow, 1 border, 2 inside
area[M:M + H, M:M + W] = 1
area[M + 1:M + H - 1, M + 1:M + W - 1] = 2
corner = np.zeros(error.shape, bool)
for y in (slice(0, M + 32), slice(M + H - 32, None)):
    for x in (slice(0, M + 32), slice(M + W - 32, None)):
        corner[y, x] = True
for name, mask in (("shadow, edges", (area == 0) & ~corner), ("shadow, corners", (area == 0) & corner), ("border", area == 1), ("inside", area == 2)):
    e = error[mask]
    print(f"{name:16} {e.size:7} px  equal {100 * (e == 0).mean():6.2f}%  within 1 {100 * (e <= 1).mean():6.2f}%  within 2 {100 * (e <= 2).mean():6.2f}%  largest {e.max()}")
if len(sys.argv) > 3:
    Image.fromarray(np.where(error > 0, np.minimum(255, 40 + error * 8), 0).astype("uint8")).save(sys.argv[3])
