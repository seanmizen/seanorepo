#!/usr/bin/env python3
"""Writes decoration.svg of the two title bar themes.

The shadow has the same numbers as explorer/src/kde/shadow.cpp. Aurorae cannot
fade an edge near its corner, so there the shadow is a little too dark.
"""
import base64
import struct
import zlib
from math import erf, sqrt
from pathlib import Path

OUT = 24  # the padding in winlike-*rc
ACTIVE = [(0.147, 2.185, 0.25, 0.32, -0.15), (0.242, 7.935, 2.0, 3.1, 2.66)]
INACTIVE = [(0.168, 2.678, 1.95, 2.93, -0.31), (0.169, 5.879, 0, -0.13, 1.37)]
# Border colour and opacity (active, inactive), and the title bar colour.
THEMES = {
    "winlike-dark": ((("#3a3a3a", 0.659), ("#565656", 0.502)), ("#000000", "#2b2b2b")),
    "winlike-light": ((("#ffffff", 1), ("#565656", 0.502)), ("#ffffff", "#ffffff")),
}


def cover(at, low, high, sigma):
    return (erf((at - low) / (sigma * sqrt(2))) - erf((at - high) / (sigma * sqrt(2)))) / 2


def alpha(blurs, x, y, size=400):
    """The shadow at x, y. A window of size x size starts at 0, 0."""
    light = 1
    for a, sigma, dx, dy, grow in blurs:
        light *= 1 - a * cover(x + 0.5, dx - grow, size + dx + grow, sigma) * cover(y + 0.5, dy - grow, size + dy + grow, sigma)
    return round(255 * (1 - light))


def png(width, height, pixel):
    rows = b"".join(b"\0" + b"".join(bytes((0, 0, 0, pixel(x, y))) for x in range(width)) for y in range(height))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")
    return base64.b64encode(data).decode()


def image(x, y, w, h, pixel):
    return f'<image x="{x}" y="{y}" width="{w}" height="{h}" xlink:href="data:image/png;base64,{png(w, h, pixel)}"/>'


def frame(prefix, top, blurs, border, fill):
    """Nine parts: OUT of shadow, 1 of border, and 8 for the middle."""
    colour, opacity = border
    size, far, mid = 400, OUT + 9, 200
    line = lambda x, y, w, h: f'<rect x="{x}" y="{top + y}" width="{w}" height="{h}" fill="{colour}" fill-opacity="{opacity}"/>'
    at = lambda x, y: alpha(blurs, x, y, size)
    parts = {}
    for name, right, bottom in (("topleft", 0, 0), ("topright", 1, 0), ("bottomleft", 0, 1), ("bottomright", 1, 1)):
        ox, oy = right * far, bottom * far  # where the part starts
        wx, wy = (size - 1 if right else -OUT), (size - 1 if bottom else -OUT)  # the same place at the window
        # The first pixel next to an edge must have the value of that edge.
        def pixel(x, y, wx=wx, wy=wy):
            x, y = wx + x, wy + y
            inx, iny = 0 <= x < size, 0 <= y < size
            if inx and iny:
                return 0
            if inx:
                return at(mid, y)
            if iny:
                return at(x, mid)
            return at(x, y)
        bx, by = (far if right else OUT), (far if bottom else OUT)
        parts[name] = image(ox, top + oy, OUT + 1, OUT + 1, pixel) + line(bx, by, 1, 1)
    parts["top"] = image(OUT + 1, top, 8, OUT, lambda x, y: at(mid, y - OUT)) + line(OUT + 1, OUT, 8, 1)
    parts["bottom"] = image(OUT + 1, top + far + 1, 8, OUT, lambda x, y: at(mid, size + y)) + line(OUT + 1, far, 8, 1)
    parts["left"] = image(0, top + OUT + 1, OUT, 8, lambda x, y: at(x - OUT, mid)) + line(OUT, OUT + 1, 1, 8)
    parts["right"] = image(far + 1, top + OUT + 1, OUT, 8, lambda x, y: at(size + x, mid)) + line(far, OUT + 1, 1, 8)
    parts["center"] = f'<rect x="{OUT + 1}" y="{top + OUT + 1}" width="8" height="8" fill="{fill}"/>'
    return "\n".join(f'<g id="{prefix}-{name}">{body}</g>' for name, body in parts.items())


for theme, (borders, fills) in THEMES.items():
    side = 2 * (OUT + 1) + 8
    svg = f"""<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{side + 20}" height="{2 * side + 10}" viewBox="0 0 {side + 20} {2 * side + 10}">
<!-- decoration/make-theme.py writes this file. -->
{frame("decoration", 0, ACTIVE, borders[0], fills[0])}
{frame("decoration-inactive", side + 10, INACTIVE, borders[1], fills[1])}
<g id="decoration-maximized-center"><rect x="{side + 10}" y="0" width="8" height="8" fill="{fills[0]}"/></g>
<g id="decoration-maximized-inactive-center"><rect x="{side + 10}" y="{side + 10}" width="8" height="8" fill="{fills[1]}"/></g>
</svg>
"""
    path = Path(__file__).parent / theme / "decoration.svg"
    path.write_text(svg)
    print(path, len(svg))
