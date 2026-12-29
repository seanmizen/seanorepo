# Measured spec: Windows 10 Explorer

These numbers come from a real Windows 10 (22H2, 100% scaling), measured with
[`measure/capture-explorer.ps1`](../measure/capture-explorer.ps1). The captures
are not in this repository, because they contain Microsoft artwork.

**The rule:** geometry and colours match exactly. Text does not: Segoe UI is
not free, and Linux draws letters differently.

All sizes are in pixels. `x` and `y` start at the top left of the window.

## Window (1086 x 633)

| Part | y | Height | Dark | Light |
|---|---|---|---|---|
| Window border (all edges) | 0 | 1 | see "Window border" | the same |
| Title bar | 1 | 30 | `#000000` | `#ffffff` |
| Ribbon tabs | 31 | 23 | `#000000` | `#ffffff` |
| Line | 54 | 1 | `#2b2b2b` | `#dadbdc` |
| Ribbon | 55 | 91 | `#202020` | `#f5f6f7` |
| Line | 146 | 1 | `#2b2b2b` | `#dadbdc` |
| Address row | 147 | 35 | `#191919` | `#ffffff` |
| File list | 182 | 427 | `#202020` | `#ffffff` |
| Status bar | 609 | 23 | `#333333` | `#ffffff` |

### Window border

It is 1 px wide, and partly transparent, so the desktop shows through it. We
measured it on a white and on a black picture.

| Window | Dark | Light |
|---|---|---|
| With the focus | `#3a3a3a`, 66% | `#ffffff`, 100% |
| Without the focus | `#565656`, 50% | the same |

Without the focus, the title bar is `#2b2b2b` in dark mode and `#ffffff` in
light mode.

### Window shadow

It is black, and the same in dark and light mode. It is not the same on each
side. Two soft shadows give it to 2 of 255. `Grow` makes the shadow larger than
the window on all sides.

| Window | Opacity | Sigma | Right | Down | Grow |
|---|---|---|---|---|---|
| With the focus | 14.7% | 2.185 | 0.25 | 0.32 | -0.15 |
| | 24.2% | 7.935 | 2 | 3.1 | 2.66 |
| Without the focus | 16.8% | 2.678 | 1.95 | 2.93 | -0.31 |
| | 16.9% | 5.879 | 0 | -0.13 | 1.37 |

`measure/compare.py` compares our window with Windows on the same picture:

| Area, on white | Equal | Within 1 of 255 | Largest difference |
|---|---|---|---|
| Border | 100% | 100% | 0 |
| Shadow, with the focus | 73% | 99.9% | 2 |
| Shadow, without the focus | 89% | 99.9% | 2 |

## Title bar

| Part | Value |
|---|---|
| Caption buttons (width x height) | minimise 47 x 30, maximise 46 x 30, close 47 x 30 with the window border |
| Hover fill of maximise and close | 45 x 29. The left column and the bottom row stay clear |
| Symbols | 10 x 10, lines of 1 px, 9 px from the top of the title bar |
| Maximise button, hover | dark `#1a1a1a`, light `#e5e5e5` |
| Close button, hover | `#e81123` |
| Folder icon | x 11, 16 x 16 |
| Quick access separator | dark: `#4f4f4f` `#181818` `#4f4f4f` (3 px), light: `#a5a5a5` (1 px) |
| Separators at x | 31 and 101 |
| Title text | x 110 |

Explorer draws the separators, not the window manager. Thus our Explorer must
draw its own title bar.

### Title bars of other programs

KWin draws these with our theme in `decoration/`. A comparison of the area of
the three buttons (140 x 30 px) with the captures gave this result:

| State | Dark | Light |
|---|---|---|
| Rest, maximise hover | largest difference 5 of 255 | only the soft edges of the close symbol differ, by 50 at most |
| Close hover | no capture (the file shows the rest state) | largest difference 5 of 255 |

These values are our choice, because no capture shows them:

| Part | Dark | Light |
|---|---|---|
| Inactive text and symbols | `#aaaaaa` | `#999999` |
| Pressed minimise and maximise | `#333333` | `#cccccc` |
| Pressed close | `#f1707a` | `#f1707a` |
| Restore symbol | two outlines of 8 x 8 | the same |
| Minimise hover fill | 46 x 29 | the same |
| Icon and title | x 11, then 7 px of space | the same |

Limits of the theme engine (Aurorae):

- The colours of a theme are fixed. A theme cannot follow the colour scheme, so there are
  two themes, and `setup.sh` selects one.
- The shadow along an edge cannot fade near a corner. So about 4% of the pixels at the
  corners are too dark, by 31 of 255 at most. Our Explorer does not have this limit.

## Address row

| Part | x | y | Size |
|---|---|---|---|
| Back, Forward, Recent | 5 | 149 | 77 x 30 |
| Up | 82 | 152 | 24 x 29 |
| Address bar, with border | 107 | 153 | 688 x 22 |
| Search box, with border | 807 | 153 | 266 x 22 |
| Space between them (drag to resize) | 795 | | 12 |

### Address bar: sizes

`x` starts at the left border of the bar.

| Part | Value |
|---|---|
| Folder icon | x 5, y 3, 16 x 16 |
| First chevron | x 21, 14 wide |
| Name | 5 px, the text, 4 px |
| Chevron | 14 wide, symbol 5 x 7 |
| History button | 17 wide, symbol 10 x 7 |
| Refresh button | 20 wide |
| Text state | text at x 25 |

### Address bar: colours

| Part | Dark | Light |
|---|---|---|
| Border | `#535353` | `#d9d9d9` |
| Background | `#191919` | `#ffffff` |
| Symbols | `#808080` | `#808080` |
| Hover, fill and edge | `#434343` `#212121` | `#e5f3ff` `#cce8ff` |
| Pressed or menu open, fill and edge | `#212121` `#131313` | `#cce8ff` `#99d1ff` |
| Text state, frame | `#535353` | `#0078d7` |
| Text state, history button | `#212121` | `#ffffff` |
| Selected text | `#0078d7` | `#0078d7` |

### Address bar: behaviour

| Action | Result | Seen on Windows |
|---|---|---|
| Point at a name or its chevron | Both light together | Yes |
| Press a name | The text moves 1 px right and 1 px down | Yes |
| Click a chevron | The symbol points down, and the menu opens | Yes |
| Click the empty space | Text state, all selected | Yes |
| Ctrl+L, Alt+D | Text state, all selected | Yes |
| F4 | Text state, cursor at the end, history list open | Yes |
| Esc in the text state | One Esc shows the folders again | Yes |
| Ctrl+E, Ctrl+F, F3 | The search box gets the focus | Yes |
| The last folder has no subfolders | It has no chevron | From Sean |
| The path is too long | The first chevron changes to an overflow menu | From memory |

### Folder menu

The menu is light in dark mode too. We copy that.

| Part | Value |
|---|---|
| Position | 19 px left of the chevron, on the bottom border of the bar |
| Border | `#646464`, 1 px |
| Background | `#f2f2f2`, and `#f0f0f0` for the left 32 px |
| Row | 21 high, first row at y 3 |
| Icon | x 11, 16 x 16 |
| Text | x 39. The folder in the current path is bold |
| Shadow | 5 px, right and bottom |
| Row, hover | `#c3def5`, and `#c1dcf3` on the left part. It starts at x 3 and stops 5 px before the right edge |

## File list

| Part | Value |
|---|---|
| Header | 25 high, column lines dark `#636363`, light `#e5e5e5` |
| Row | 22 high, with 21 between rows |
| First row | y 213 |
| Icon | x 245, 16 x 16 |
| Row, hover, dark | `#4d4d4d`, no edge |
| Row, selected, dark | `#777777`, edge `#3c3c3c`. Hover does not change it |
| Row, selected, light | `#cce8ff`, edge `#99d1ff`. Hover does not change it |
| Navigation pane | 222 wide, line at x 225: dark `#2b2b2b`, light `#f7f7f7` |

## Context menus

All menus of Explorer have this look. The folder menu of the address bar is
different. It has its own table above. `x` and `y` start at the border.

| Part | Dark | Light |
|---|---|---|
| Border, 1 px | `#a0a0a0` | `#a0a0a0` |
| Background | `#2b2b2b` | `#eeeeee` |
| Highlight | `#414141` | `#ffffff` |
| Line between groups | `#808080` | `#919191` |
| Text | `#ffffff` | `#000000` |
| Text, disabled | `#6d6d6d` | `#6d6d6d` |
| Box of the check mark, 22 x 22 | `#414141` | `#90c8f6` |

| Part | Value |
|---|---|
| Row | 22 high, the first at y 5, and 5 below the last |
| Line between groups | 7 high, drawn at 3, from x 11 to 11 before the right edge |
| Highlight | 3 px from the left and right edges |
| Icon | x 11, 16 x 16 |
| Text | x 35. The menu is 79 px wider than the end of the longest text |
| Arrow of a submenu | 7 x 13, its point 11 px from the right edge |
| Shadow | About 5 px, right and bottom |

The capture of the check mark is from the column menu, which has a slightly
different background in light mode (`#f2f2f2`).

## Sort order

| Action | Result |
|---|---|
| First click on Date modified or Size | Descending. Folders last |
| Second click on them | Ascending. Folders first |
| Name, descending | Folders last |
| Type, descending | Folders first |

## Search

**This differs from Windows on purpose (Sean, 2026-12-29).** Windows shows one
list. We show two: names above, text in files below. Each pane has the full
width, so all the columns stay visible. The lower pane has no equivalent in
Windows 10, so it uses the measured numbers of the Details view.

| Part of ours | Value | From |
| --- | --- | --- |
| Rows of the text pane | 21 px apart, highlight 22 px | Details view |
| Title of the text pane | 25 px high, colour of the column header | Details view |
| Divider | 1 px, colour of the navigation divider | Navigation pane |
| Text pane, first height | 200 px | Our choice |
| Name results | Details view with one more column, Folder (240 px) | Our choice |

## Not measured yet

These parts of the search are not captured. `measure/capture-explorer.ps1
-Part search` captures them. Until then, our version is the nearest measured
value or our choice:

- The search results page: its row layout, its columns, and the highlight of the
  found text.
- The text while it works ("Working on it...") and when it finds nothing ("No
  items match your search."), and the position of both.
- The window title and the address row during a search.
- The time before a search starts (we wait 250 ms).
- Esc, Back and Forward during a search. In ours, Esc and Back close the search,
  and Forward does not open it again.
- The Stop symbol in place of Refresh.
- The preview pane and the details pane: width, colours, and text when no file is
  selected.
- The divider of a side pane: colour, hover, and the width that the pointer can
  hold.
- The progress bar in the address bar. Ours has none.

Other parts:

Ribbon buttons (captured, not measured), the maximised window, the inactive window, pressed caption
buttons, minimise hover, close hover in dark mode, row hover in light
mode (we use `#e5f3ff`, the hover colour of the address bar), scroll bar states, and other scaling values.

## How close the address row is

The test `pixels` checks the sizes and the fills. A comparison of our image
with the captures gave this result: the borders and the backgrounds are
identical. The symbols differ only in the softness of their edges.
