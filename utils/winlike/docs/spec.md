# Measured spec: Windows 10 Explorer

These numbers come from a real Windows 10 (22H2, 100% scaling), measured with
[`measure/capture-explorer.ps1`](../measure/capture-explorer.ps1). The captures
are not in this repository, because they contain Microsoft artwork.

**The rule:** geometry and colours match exactly. Text matches only if you use
Segoe UI from your own Windows (`fonts/winlike-fonts`). It is not free, so we do
not have it, and Linux draws letters a little differently.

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

### History list

The list of the arrow at the right end of the bar. We measured it in dark mode.

| Part | Value |
|---|---|
| Position | Below the bar, from its left edge to the right edge of the arrow |
| Border | `#0078d7`, 1 px |
| Row | 16 high, icon 16 x 16, text 24 px from the left edge of the list |
| Rows that show | 14, then a scroll bar. It is light in dark mode too: `#f0f0f0`, `#cdcdcd`, arrows `#606060` |
| Current row | `#0078d7` with white text |
| Arrow, hover | `#1b2931`, edge `#227299` |
| Arrow, pressed | `#1c3947`, edge `#26a0da` |
| Arrow, list open | `#434343`, edge `#838383` |

| Action | Windows 10, tested | Ours |
|---|---|---|
| Click on the arrow | Opens when the button goes up. All the text is selected, and the open place is the current row | Yes |
| Click on the arrow again, F4 | Closes the list. The text state stays | Yes |
| F4, list closed | As the arrow, but the cursor is at the end | Yes |
| Alt+Down in the text | Opens the list | Yes |
| Pointer on a row | The row is current. The text does not change. The row stays when the pointer leaves | Yes |
| Wheel | Three rows. The row below the pointer is current | Yes |
| Down, Up, Home, End, Page Down | Moves the row. The text and the icon of the bar follow | Yes |
| Esc | Closes the list and puts the text back. A second Esc shows the folders | Yes |
| Tab | Closes the list | Yes |
| Alt+Up | Closes the list and goes to the parent folder | Only closes the list |
| A letter | Goes to the text. The list stays, with no current row | Yes |
| Click outside | Closes the list. The text state stays | Yes |
| The text changed | Refresh becomes an arrow, "Go" | Yes |
| The icons | One for each kind of place | A folder for each folder |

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

## Navigation pane

| Part | Value |
|---|---|
| Row | 24 high, 8 more between two groups |
| Pin symbol of a pinned folder | 11 x 10, 14 px from the right edge, `#95a0a6` |
| Row, hover | dark `#4d4d4d`, light `#e5f3ff` |

The current row is the row that the user clicked. A folder in Quick access has a
second row in This PC, and that one does not change.
The clicked row becomes current at once, before its folder is open. If the folder
does not open, the row before it is current again.

Only a click makes the row in Quick access current. Back, and a link to the
folder, make the row in This PC current. We did not measure the address bar, or a
folder that is only in Quick access. For that folder, we use its row there.

### A folder with 40,000 files

Measured on a hard disk, while other programs used the processor. The first files
show after about 0.3 s, and the last change is after about 1.5 s. A sort by type
needs more than 3.5 s. During the sort, the old rows stay, and the address bar
shows the progress. The End key shows the last page after about 2.3 s.

| Current row | Dark: fill, 1 px edge | Light: fill, 1 px edge |
|---|---|---|
| Focus in the pane | `#626262`, `#383838` | `#cde8ff`, none |
| Focus in the pane, pointer on the row | `#777777`, `#383838` | `#cce8ff`, `#99d1ff` |
| Focus in the files | `#333333`, `#1d1d1d` | `#d9d9d9`, none |

Ours: with the focus in the files, the pointer on the row gives the second line
of the table. Without a click, the row in This PC is the current one.

## Drag of a place

| Drag | To | Label | Result |
|---|---|---|---|
| Folder icon of the address bar | "Quick access", or between two pinned rows | "Pin to Quick access" | Pin |
| The same | A folder, or the empty part of the files | "Create link in Alpha" | Link |
| "Quick access" | A folder, or the empty part of the files | "Create link in Alpha" | Link |
| Pinned folder | Between two pinned rows | "Pin to Quick access" | Moves the pin |

| Part | Value |
|---|---|
| Picture | 104 x 104, and a shadow of 4 px at the right and the bottom. The pointer is at 52, 93 |
| Fill of the picture | 35% opaque: `#ddf1fc` at the top, `#c9ebfc`, `#ade0fa` at the bottom |
| Edges of the picture | `#99ddfc`, then `#d2eefc`, 1 px each, 35% opaque |
| Icon in the picture | 96 x 96, 75% opaque |
| Label | 20 high, 11 px right of the pointer and 13 below it. White, edge `#767676` |
| Text of the label | Starts at x 20. `#0033cc`, and the name of the folder `#000066` |
| Insert line | Black, 2 px, from x 33 to 6 px before the scroll bar. Its ends are 6 px high |
| Target row | The colours of a current row with the focus, or of a selected file |

Ours: the part of a pinned row that means "between two rows" is 6 px at each
edge. The label is a part of the window, so it stays in the window. A link to a
folder is a symbolic link, "Alpha - Shortcut". A link to Quick access is a link
file of the desktop.

## Drags of files

A drag starts from the icon or the name, after 4 px. All selected files go. The
keys count until the drop.

| Keys | Same drive | Different drive |
|---|---|---|
| None | "Move to Beta" | "Copy to Beta" |
| Ctrl | "Copy to Beta" | "Copy to Beta" |
| Shift | "Move to Beta" | "Move to Beta" |
| Alt, or Ctrl and Shift | "Create link in Beta" | "Create link in Beta" |

| Drag | To | Windows |
|---|---|---|
| File | Its own folder, a different file, itself, the search box | No label, and a drop does nothing |
| File, with Ctrl | Its own folder | "Copy to Alpha". The drop makes "notes - Copy.txt" and selects it |
| Folder | Itself | No label |
| File | "Quick access" | "Pin to Quick access" in red, with a forbidden sign |
| File | "This PC" | A forbidden sign, and no label |
| File | A row of the navigation pane, a name in the address bar | The label for that folder, and the row or the name lights |
| File, right button | A folder, or its own folder | A menu: Copy here, **Move here**, Create shortcuts here, Cancel. The usual action is bold |

| Part | Value |
|---|---|
| Label for a move | An arrow from x 2 to 14, `#0033cc` |
| Label for a copy | A plus of 10 x 10 at 5, 5, 2 px thick, `#0033cc` |
| Label for a drop that is not possible | A ring of 12 px with a line, and the text, `#cc0000` |
| More than one file | The first files one behind the other, and their number: white on `#0074cc`, 15 x 15 with a white edge, in the middle |

After a move, the files are gone from the list and no row is selected. Ctrl+Z
puts them back.

Ours:

- All files must be on the drive of the target for a move without a key. If one is
  on a different drive, the drop copies all of them.
- A name in the address bar that is already the folder of the file shows no label.
  Windows shows "Move to Alpha" there, but the files are in Alpha.
- The program that has the files always hears "copy", also for a move. We do the
  work, so that program must not delete a file.
- If the other program does not permit a move, the drop copies.
- A drop of a web address does nothing.
- KWin draws the pointer of a drag from the cursor theme, and Breeze adds a green
  plus to it. The plus covers a part of our sign. A cursor theme of winlike can
  repair this.
- Where a drop does nothing, KWin shows a forbidden sign. Windows shows the arrow.
- A copy and paste in one folder makes "notes - Copy.txt" too, and asks nothing.
- One drop is one step of Undo, also for many copies in their own folder. A drop
  that makes more than one link has one step for each link.
- A drag with a file whose name is not valid text does not start. A message tells why.
- After a drop or a paste, the new files are selected, and the list goes to the first
  one. If the user selects a different file before the end, that selection stays.

| Drag that stays at one place | Value | From |
|---|---|---|
| Edge of a list or of the navigation pane where it scrolls | 11 px | `DD_DEFSCROLLINSET` of the Windows SDK |
| Time to the first step, and between two steps | 50 ms | `DD_DEFSCROLLDELAY`, `DD_DEFSCROLLINTERVAL` |
| One step | One line of the scroll bar | Ours |
| Time until a closed folder in the navigation pane opens | 1000 ms | Not measured. Firefox has this value for Windows |

The folder stays open after the drag. A folder in the list does not open.

## Columns

The menu of the header has Size Column to Fit, Size All Columns to Fit, the
columns, and More... "Choose Details" is 341 x 450 with its title bar.

We have these columns: Name, Date modified, Type, Size, Attributes, Date
accessed, Date created, File extension, Folder, Folder path, Group, Link target,
Owner and Permissions. Windows has about 300, but not Group and Permissions. In the menu, we leave out Authors, Tags and Title.
Files on Linux do not give them without an indexer.

Ours: all folders share one set of columns and one sort order. Windows keeps them
for each folder.

## Rename

Measured on Windows 10:

| Action | Result |
|---|---|
| F2 | The editor has the name without its extension selected. A second F2 changes nothing |
| Tab, Shift+Tab | Gives the name, then opens the editor on the next file or the one before. From the last file it goes to the first |
| Tab with an empty name | The name stays, and the editor goes to the next file |
| F2 with many files | One editor, at the current file. All stay selected |
| Enter with `x` | `x (1).txt`, `x (2).txt`, `x (1).jpg`. Each extension has its own numbers |
| Order | From the file with the editor to the end, then from the top |
| A typed extension | Windows ignores it. Each file keeps its own |
| `x (7)` | The numbers start at 7 |
| A name that is taken | Windows goes to the next free number |
| No change to the text | No file changes |
| Tab with many files | All get their names, then the editor opens on the next file |
| Undo | One step for all the files |

Ours: the names of the chosen files are taken too. Thus files that are `x (1)` to
`x (3)` become `x (4)` to `x (6)`. Windows leaves one of them as it is.

## New

Measured on Windows 10: the menu has Folder and Shortcut, a line, and then the
types that the programs gave. "Text Document" makes `New Text Document.txt`, and
the editor opens with the name selected, without the extension.

Ours: the types are Text Document and the files in the templates folder of the
user. A new file starts with the name of its template. Links, folders and hidden
files in that folder do not show. Shortcut asks for a location, and makes the link
only if something is there.

## Recycle Bin

Windows gives the columns Name, Original Location, Date Deleted, Size, Item type
and Date modified, in this order. The widths are ours.

- A deleted file does not open. Open shows its properties.
- Delete is for ever. Delete and Empty Recycle Bin ask first.
- Restore puts a file back. If its folder is gone, the folder comes back too. If a
  different file has the name now, the system asks. Without an answer, it replaces nothing.
- Restore all items and Empty Recycle Bin are in the menu of the empty part.
- The navigation pane hides the bin by default, as Windows. The menu of the empty
  part of the pane shows it.
- On the desktop, the bin is a normal link that the user can delete. The menu of the
  taskbar makes or deletes it. `setup.sh` makes the link on the first run only.

## Menu of the taskbar

A right click on the taskbar shows the menu of KDE, complete and in its order. Below
it is one section of ours. All that we add goes in this section.

| Entry | Effect |
|---|---|
| System Monitor | Starts the program for processes. The entry has the name of that program |
| Show Desktop | Hides all windows, or shows them again |
| Recycle Bin on Desktop | Makes the link, or deletes each link to the bin. The tick comes from a look at the desktop |

An entry does not show if its program is not installed. The settings of the taskbar are
in the entry of KDE, "Show Panel Configuration". The plugin in `taskbar/` loads the
plugin of KDE and gives it each call, so a new entry of KDE shows too.

The taskbar touches the edges of the screen. KDE makes it float, with round corners.
`taskbar/edges.js` turns that off one time for each user, so a later choice stays.

## Copies and conflicts

KDE copies the files. The window "Replace or Skip Files" is ours. Windows is measured
only where the table says so. [W2], [W4] and [W5] are in `feature-research.md`.

| Step | Windows | KDE | Ours |
|---|---|---|---|
| Progress | One window for all copies, with speed [W2] | A notification for each copy | KDE |
| Pause, cancel | Yes [W2] | Yes, in the notification | KDE |
| A file with the same name | Replace, Skip, Compare info (measured) | Overwrite, Rename, Skip | Our window: Replace, Skip, Keep both |
| Sizes and dates | In "Compare info" [W5] | Yes | In our window, at once |
| Keep both | In "Compare info". The copy gets a number [W5] | Rename, by hand | One button: `a (2).txt` |
| The same answer for all | Yes [W4] | Yes | A check box |
| When it asks | At the end of the copy [W2] | During the copy | KDE |
| Folders with the same name | They merge, with no question [W2] | It asks | They merge. Each file in them that conflicts gets a question |
| A folder and a file with one name | Not measured | It asks | KDE |
| No permission | Not measured | An error, and the copy stops | KDE |
| A full disk | Not measured | An error before the copy starts | KDE |

- Replace has the focus, as in Windows. Esc and the close button cancel all the work.
- Nothing changes in a conflict before the answer. A move that skips a file keeps it
  in the old place.

## Names and special files

A disk or an archive can come from a different person. These rules are ours, not
those of Windows. The tests are in `explorer/tests/test-hostile.cpp`.

| Item | Rule |
|---|---|
| A character that nobody sees, or that turns the text around | It shows as a mark, "[U+202E]". The name does not change, and a rename starts with the real name |
| A name that looks like HTML | It shows as it is, also in a tooltip and in a message |
| A name that is not valid UTF-8 | KDE gives two such files the same address. The file shows, and each command refuses it with a message |
| A pipe, a socket or a device | It shows. Open refuses it with a message |
| `.hidden` that is not a normal file, or larger than 1 MB | It hides nothing. KDE opens it and can wait for ever, so a simple list of the folder takes the place of the one of KDE |
| `.hidden` in a search | It hides the same files as in the folder |
| A network share that is mounted as a folder | A search does not enter it, except if the search starts there |
| A line of text with many matches | Only the matches in the text that shows count |
| Folders that wait in a search | At most 200,000. The search leaves out the others |

## Search

The results have their own layout, which is remembered. It is the Content view
until the user chooses another view. The view of the folders does not change. x
counts from 1 px before the list, which is 858 px wide in the captures. y counts
from the top of a row.

| Content view of the results | Value |
|---|---|
| Row | 48 high, the first one 7 px below the address row |
| Line between rows | y 47, `#dcdcdc`, from x 19 to 10 px before the right edge. None after the last row |
| Icon | 48, 8. 32 x 32 |
| Name | Text at x 87, 15 px font, base line y 20 |
| "Date modified:" and the date | x 87, base line y 38 |
| Path of the folder | x 387, base line y 21 |
| "Size:" and the size | x 561, base line y 21 |
| Labels | dark `#dedede`, light `#6d6d6d`. The values have the colour of the name |
| Row, hover or selected | From x 15 to the right edge, 49 high: it starts on the line above. Colours of the Details view |
| That line in the highlight | selected: dark `#adadad`, light `#84bcea`. Hover: dark `#4d4d4d`, light `#c6d4e0` |

| Details view of the results | Value |
|---|---|
| Columns | Name 161, Date modified 144, Type 120, Size 80, Folder 120 |
| Folder | The name, then the folder above it: "Beta (D:\Alpha)" |

| Match in a name | Dark: fill, edge | Light: fill, edge |
|---|---|---|
| First 2.0 s | `#a68c0d`, `#ffab00` | `#ffe566`, `#ffab00` |
| Start of the fade, 1.5 s, linear | `#bca409`, `#ffaf00` | `#ffe74c`, `#ffaf00` |
| After the fade | `#636316`, `#fffd00` | `#ffffb2`, `#fffd00` |

The box is 21 high in the Content view and 16 high in the Details view. After the
fade, its fill is yellow, 30% opaque.

| Part | Value |
|---|---|
| Address bar | One step: "Search Results in Alpha", with its own icon |
| Address bar during the search | Dark: all of the bar is `#808080` with an edge of `#888888`, and `#0f651f` fills it from the left. The history arrow is hidden. Ours has the same colours, but a part that moves, because we do not know how much is left. It comes after 0.3 s, our choice. Light: not measured |
| Search box with text | A cross in place of the magnifier: dark `#9a9a9a`, light `#707070` |
| Nothing found | "No items match your search.", in the middle, dark `#ffffff`, light `#6d6d6d` |
| Results after the last key | About 0.65 s. Ours starts the search after 0.25 s |
| Esc | One time closes the search |
| Back, then Forward | Closes the search, then opens it again. In ours, Forward does not open it again |

**The text pane differs from Windows on purpose.** It is below the names, and
shows the text in the files. Windows 10 has no such pane, so it uses the measured
numbers of the Details view.

| Part of ours | Value | From |
| --- | --- | --- |
| Rows of the text pane | 21 px apart, highlight 22 px | Details view |
| Title of the text pane | 25 px high, colour of the column header | Details view |
| Divider | 1 px, colour of the navigation divider | Navigation pane |
| Pointer on a divider | As on the edge of the window. Only the edge of a column has the split pointer | Measured |
| Text pane, first height | 200 px | Our choice |
| Path and size in a list of another width | They move with the width | Our choice |
| Order of the results | By name | Our choice |
| Click on the step in the address bar | Searches again | Our choice |

### Text pane

This pane is our own idea, so Windows has no numbers for it. It works as the
search view of VS Code does.

| Item | Behaviour |
|---|---|
| Rows | Folders first, then files, then the lines of each file. Each level is 10 px to the right |
| Folder that holds only one folder | One row for both: `src/ui` |
| Number after a name | The lines below it |
| New rows | Open. After "Collapse all" they are closed |
| Flat list | A button beside "Expand all". Each file one time, with its folder in grey, in the order of the folders. Remembered. Our choice |
| During the search | The title says "still searching", with dots that move. No percentage: ripgrep does not know the total |
| Arrow, or Left and Right | Closes and opens a row. Left on a closed row goes to the row above it |
| `*` | Opens all that is below the row |
| Enter or double-click | Opens a file. Closes or opens a folder |
| Folder and files selected together | A command uses the files only |

## Speed

`explorer/tests/bench-lists.cpp` measures large lists. These numbers are from a
container with 4 processors on a busy computer, on 2026-12-29. Compare them with
each other, not with a different computer.

| 40,000 files | Before | After |
|---|---|---|
| First files | 75 ms | 18 ms |
| All files | 9,700 ms | 720 ms |
| Sort by type | 5,000 ms | 85 ms |
| Sort by owner | 400 ms | 83 ms |
| Sort by name, date or size | 190 to 330 ms | 29 to 107 ms |
| One page of scrolling | 5 ms | 3 ms |
| One page of a view | not there | 1 ms to 8 ms. Medium icons is the slowest, with the most names |
| Change to another view | not there | 4 ms to 25 ms |

| Search of a whole disk | Before | After |
|---|---|---|
| Time | 8,000 ms | 1,700 ms |
| Processor time of the Explorer | 11,700 ms | 4,200 ms |
| Longest time without an answer | 58 ms | 21 ms |

Windows 10 on a computer with a hard disk, with the same number of files: the
first files after about 300 ms, all after about 1,500 ms, and more than 3,500 ms
for a sort by type. During a sort, the old rows stay on the screen.

What makes the difference:

- KDE needs 0.5 s to 0.7 s to list the 40,000 files. We cannot make that faster.
- The table sorts itself, with one ready key for each name. New files show
  together, at most each 100 ms.
- The end of the name gives the type, as in Windows. Only if the name does not say,
  or for a link, a thread reads the file, and only when its row shows. The row has a
  plain icon until then. A file that changes keeps its old icon until the new one comes.
- To open a file, a thread looks at it first. Thus a slow disk does not stop the window.
- Dates stay in UTC until a row shows. The change to local time took about 0.012 ms
  for each file, also for each file that a search of names only passes.
- `ripgrep` was not the slow part: 640 ms of processor time. It has the lowest
  priority now, and half of the processors, for a slow disk or a small computer.
- A thread reads the output of `ripgrep`, makes the lines and looks up their files.
  The main thread gets complete lines, at most 500 at a time. If it is busy, the
  search waits. A stop does not wait for the thread, so a disk that never answers
  does not matter. No line of an old search shows in a new one.

## The eight views

Measured in two lists: 6 files in 858 x 519, and 22 files in 788 x 427, where a scroll
bar takes 17. x and y count from the left and the top of the list. `src/ui/viewlayout.cpp` has these numbers,
and no other file has them.

| View | Picture | Highlight | From one file to the next | Name, from the highlight |
|---|---|---|---|---|
| Extra large icons | 256 | 271 x 276 | Shared width, 277 down | Below the picture, in the centre |
| Large icons | 96 | 105 x 116 | Shared width, 117 down | Below the picture, in the centre |
| Medium icons | 48 | 74 x 68 | Shared width, 69 down | Below the picture, in the centre |
| Small icons | 16 | 308 x 20 | 309 to the right, 21 down | x 20, 202 wide |
| List | 16 | 20 high. Width: longest name + 24 | 21 down. Then right | x 20 |
| Details | 16 | See the Details view | 21 down | |
| Tiles | 48 | 250 x 52 | 254 to the right, 56 down | x 57, 189 wide |
| Content | 32 | 49 high, up to the right edge | 48 down | x 43, 15 px font |

- The first highlight is at 14, 6 in all views but Details.
- Shared width: a row has as many files as fit, with 1 px or more between two
  highlights. The files then share the full width from x 14 on. So Large icons are
  120 apart in the first list, and 108 in the second.
- A thumbnail is smaller than an icon and stands at the bottom of its place. Free
  around it, left and top, right, bottom: 1, 4, 3 for 48 px and 2, 4, 4 for 96 px. In
  Tiles it is the middle of the picture, 45 x 43. A shadow of 3 px is at the right and
  at the bottom.
- In the icon views the picture is 2 below the top of the highlight, and the name
  is 2 below the picture. Each line of a name is 15 high. A second line makes the
  highlight 15 higher.
- Tiles: a file has its name, its type and its size, at y 2, 18 and 34. A folder
  has only its name, at y 9.
- Content: "Date modified:" and "Size:" start at x 560 in the first list and 488 in
  the second (771 without the scroll bar), with base lines at y 21 and 38 of the row.
  "Type:" is below the name. A folder has no size and no type.
- Tiles and Content do not round a size: 3,000 bytes are 2.92 KB.
- Content: the line between two rows is the one of the search results.
- We measured the List view with one column. In This PC, columns have different
  widths, 8 apart.

Ctrl and the wheel change the view, one step for each notch. Up goes through
Content, Tiles, Details, List and Small icons. Then only the size of the picture
changes, and each step is about 7% larger:

```text
16 18 20 22 23 25 27 29 31 | 33 35 38 41 44 47 50 54 58 62 67 72 77 83 89 95 102
110 118 126 136 145 156 168 180 193 207 223 239 256
```

Up to 32 the name is at the right of the picture, and then it is below it. From
Large icons (96), up gives 102 and down gives 89. The wheel stops at both ends.

| Large icons, a name with a match | Value |
|---|---|
| Start of the name | x 19 of the highlight. It does not move to the centre |
| Box of the match | 16 high. Colours of the Details view |

Ours, not measured:

- The thumbnails of 256 px. They have the free space of 96 px.
- The width of an icon view between two measured sizes. We use the line between
  them.
- A row is as high as its longest name, and 1 px more. Windows showed this for one
  row, not for two rows with names of different lengths.
- A name has two lines at most.
- A name with a match is in the centre, in all icon sizes but 96.
- In the List view, each column is as wide as its own longest name, and the wheel
  scrolls sideways.
- Page Up and Page Down move by whole rows, or by one column in the List view.
- After a change of the view, the file under the pointer stays there. If there is
  none, the current file stays in view, and else the first one.
- For an icon size without a name, no line of the menu has the mark, and no button
  of the status bar is on.

The keys are Ctrl+Shift+1 to 8, in the order of the table. Shift changes a digit to
another character on most keyboards, so ours looks at the key and not at the
character.

## Icons

There are three icon sets: `kde`, `winlike` and `windows`. `winlike-icons use NAME`
changes to one. `icons/README.md` tells how to add a set, and this section is about ours.

`icons/sets/winlike/list.toml` has one line for each icon name, and it is the one place for
all of them. A line names a picture of ours in `pictures/`, the icon of KDE (`kde`), or
the logo of the program itself (`app`). Thus the Explorer, the desktop, Dolphin and the
file dialogs show the same pictures.

- To change an icon, change its line or its file. Then run `winlike-icons build`.
- A name that is not in the list has the icon of the parent, here Breeze.
- The Explorer asks the theme for its symbols too: Quick access (`favorites`), This PC
  (`computer`), Network (`network-workgroup`), the search results
  (`folder-saved-search`), the pin (`window-pin`), Properties (`document-properties`) and the two view buttons
  (`view-list-details`, `view-list-icons`). It draws a symbol only if the theme has none.
- The Explorer always draws the arrows of the address row and the signs of a drag. Their
  points are measured on Windows, and they are the same in each set.
- All pictures are our own drawings, in the style of the yellow folder. None is a copy
  of a picture of Microsoft, and no picture has the logo of Windows.
- A picture with `-16` in its name is for 16 px, and is on whole pixels. The other
  drawing is for all larger sizes.
- Documents, Downloads, Music, Pictures and Videos have a symbol on the folder.
- The Start button is an S of one line, under the names that Plasma uses.
- Arrows, notifications, sorting, the eye, plus and minus are lines in the colour of the
  text. KDE puts the colour of the scheme in them. All other commands are in colour.
- KDE looks for a similar name in our theme before it asks the parent theme. So
  "folder-new" would give a plain folder, and the speaker of the taskbar would give a
  page of music. The theme has a link to the parent for each such name.

## Thumbnails

KDE makes them, in a program of its own, and keeps them for all programs. Dolphin
does the same, and we use its list of file types. The rules below are ours.

- The views with pictures of 32 px or more have them. The others keep the icon.
- The list asks only for the files that the user sees. After a scroll it stops the
  old work.
- The picture is in the middle, whole, and never larger than the original.
- An empty file, a folder and a disk keep their icon.
- KDE does one file at a time, and can wait 20 s for a bad PDF file. So PDF and
  PostScript files are last.
- All the work with the disk is on a different thread. On the main thread, a slow
  disk stopped the window for 7 s.
- "Always show icons, never thumbnails" is in Options, View.

## Selection box

From a screen capture of Windows Explorer in dark mode.

| Part | Value |
|---|---|
| Edge | `#0078d7`, 1 px, 100%, square corners |
| Fill | `#0066cc`, one third (85 of 255). On `#202020` it gives `#153759` |

The winlike Qt style draws it. The desktop of Plasma, the file dialogs and our
Explorer all ask the style for it (`CE_RubberBand`). Light mode uses the same
numbers. We did not measure them there.

A drag draws the box, but not a drag from the icon or the name of a file. The
files that it touches are selected at once. Ctrl changes the state of each file,
and Shift adds files. The list scrolls when the pointer is above or below it.

## Status bar

The buttons hold on to the right edge. The texts end before them, with an
ellipsis if it is necessary.

| Part | Value |
|---|---|
| Large icons button | 22 x 23, 4 px from the right side of the bar |
| Details button | 22 x 23, against the other button |
| Picture of a button | Details: 16 x 13 at 3, 4. Large icons: 14 x 11 at 4, 5. One px lower and to the right when it is on |
| On | dark `#666666`, edge `#838383`. Light `#cbe8f6`, edge `#26a0da` |

Ours, not measured: the colours below the pointer, the focus frame, and the
texts of the tooltips.

## Long menus

A menu is never higher than the screen. Ours, not measured: the arrows are 16 px
high, and a notch of the wheel moves three items. A letter goes to the next item
that starts with it. If an item has that letter underlined, that item runs.

## Keyboard and screen readers

**Source** tells how sure a row is:

- **Guide**: Microsoft describes it.
- **Ours**: our choice. Windows was not measured.

### Order of the focus

| Keys | Result | Source |
|---|---|---|
| F6 | The files, the sort buttons, the status bar, the toolbar, the navigation pane, then the files again | Guide |
| Shift+F6 | The opposite order | Guide |
| F6 to the sort buttons | The column that gives the order. The other views have no sort buttons | Guide |
| F6 to the toolbar | The first button that is on | Guide |
| F6 to the status bar | The view button that is on, or Details | Ours |
| F6 to the text pane of a search | After the sort buttons | Ours. Windows has no such pane |
| F6 to the files | The current file, or the first one. It is not selected | Ours |
| Tab, Shift+Tab | The same order, but each button of a part has a stop | Guide for the toolbar. Ours for the rest |
| Tab from the toolbar buttons | The search box. The address bar has F4 and Ctrl+L | Ours |

### Keys in each part

| Part | Keys | Source |
|---|---|---|
| Sort buttons | Left and Right go to the next column. Enter sorts, as a click does | Guide |
| Sort buttons | Space sorts, and Shift+F10 opens the menu of the column | Ours |
| Toolbar | Enter presses the button | Guide |
| Navigation pane | Up and Down open the folder at once. Enter opens the row with the focus | Ours. The guide names only Enter as the key that opens |
| Navigation pane | Plus and Minus of the number pad open and close a row | Ours |
| Navigation pane | Ctrl+Shift+E opens the rows above the open folder | Guide |
| Title bar | F10 goes to the first button, Left and Right to the others. Esc goes to the files | Ours, until there is a ribbon |
| Files | Shift+F10 opens the menu of the selected files. With no selected file, it opens the menu of the folder | Guide for a file. Ours for the folder |

A part with the focus shows it. The buttons and the sort buttons have a frame of 1 px in
the colour of their text. If the open folder has no row in the navigation pane, the frame
is on the first row. The frames are ours, not measured.

### What a screen reader gets

| Part | Name | Role |
|---|---|---|
| Files | Items View | Tree with columns |
| Sort button | The name of the column, and "Sorted ascending" or "Sorted descending" | Button |
| Status bar | The number of items, and the selection | Status bar |
| View buttons | Details, Large Icons | Radio button |
| Toolbar | Back, Forward, Recent locations, Up | Button |
| Address bar | "Address: " and the path. Each folder and each arrow is a button | Group |
| Navigation pane | Each row, its level, and if it is open, closed or selected | Tree |
| Title bar | Each button | Button |

"Items View" is the name in the guide. The other names are ours.

## Not measured yet

Until we measure these, our version is the nearest measured value or our choice:

- The text while a search works ("Working on it...").
- The colours of the address bar during a search in light mode.
- The position of "This folder is empty.".
- The pointer on the cross of the search box.
- The Content view of the results with a different width.
- The Stop symbol in place of Refresh.
- The preview pane and the details pane: width, colours, and text when no file is
  selected.
- Each row with "Ours" in "Keyboard and screen readers".
- The divider of a side pane: colour, hover, and the width that the pointer can
  hold.

Other parts:

Ribbon buttons (captured, not measured), the maximised window, the inactive window, pressed caption
buttons, minimise hover, close hover in dark mode, row hover in light
mode (we use `#e5f3ff`, the hover colour of the address bar), scroll bar states, and other scaling values.

## How close the address row is

The test `pixels` checks the sizes and the fills. A comparison of our image
with the captures gave this result: the borders and the backgrounds are
identical. The symbols differ only in the softness of their edges.
