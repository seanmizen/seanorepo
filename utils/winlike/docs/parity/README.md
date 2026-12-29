# Pixel parity with Windows

We compare our window with Windows Explorer pixel by pixel. This folder keeps
the evidence.

## 2026-12-29: window shadow and border

**Method**

1. Put a pure white picture behind Windows Explorer, and take a screenshot. Do
   the same with a pure black picture. The two together give the exact colour
   and opacity of each pixel of the shadow and the border.
2. Do the same with our Explorer in the test VM. The window has the same size,
   1086 x 633.
3. Subtract one screenshot from the other.

**Result, on white.** The numbers are the largest difference of one pixel, of
255.

| Window | Border before | Border after | Shadow before | Shadow after |
|---|---|---|---|---|
| Dark, with the focus | 74 | 0 | 49 | 2 |
| Dark, without the focus | 119 | 0 | 54 | 2 |
| Light, with the focus | 85 | 0 | 49 | 2 |
| Light, without the focus | 0 | 0 | 54 | 2 |

After the change, the border is equal in each pixel. In the shadow, 73% of the
pixels are equal with the focus, and 89% without it. Almost all others differ
by 1. On black, the shadow is equal in each pixel.

The shadow is not a copy of the pixels of Windows. It is two soft shadows with
measured numbers ([`../spec.md`](../spec.md), "Window shadow").

**The lower right corner, 12 times larger.** Left: Windows. Middle: ours before.
Right: ours after.

| Window | |
|---|---|
| Dark, with the focus | ![Corner, dark, with the focus](corner-dark-white-active.png) |
| Dark, without the focus | ![Corner, dark, without the focus](corner-dark-white-inactive.png) |
| Light, with the focus | ![Corner, light, with the focus](corner-light-white-active.png) |
| Light, without the focus | ![Corner, light, without the focus](corner-light-white-inactive.png) |

**The difference from Windows, 4 times brighter.** Black is equal. Left: before.
Right: after. The inside of the window is left empty.

| Window | |
|---|---|
| Dark, with the focus | ![Difference, dark, with the focus](difference-dark-white-active.png) |
| Dark, without the focus | ![Difference, dark, without the focus](difference-dark-white-inactive.png) |
| Light, with the focus | ![Difference, light, with the focus](difference-light-white-active.png) |
| Light, without the focus | ![Difference, light, without the focus](difference-light-white-inactive.png) |

**Not equal yet:** the inside of the window. On that day 83% of its pixels were
equal in dark mode and 93% in light mode, and the two windows showed different
folders. The ribbon, the icons and the font are different.

## Make the pictures again

```bash
measure/capture-explorer.ps1 -Part parity   # on Windows
measure/capture-ours.sh OUT                 # with the test VM
uv run --with pillow --with numpy measure/compare.py WINDOWS_PNG OURS_PNG
uv run --with pillow --with numpy measure/evidence.py CAPTURES docs/parity
```

The full screenshots show private folder names, so they are not in this
repository. Add a new section with a date for each new comparison.
