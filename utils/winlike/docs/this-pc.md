# This PC: the design

Windows shows This PC as a normal folder. We do the same, with the list that each
folder uses.

## Rules

1. This PC is a folder. It uses `FolderView`, `FileTable` and `FileList`, as each
   other folder does. There is no special page.
2. The system gives the facts. The interface does not know what a disk is. It
   shows the columns, the sections and the sizes that it gets.
3. An item says to which section it belongs. A section shows only when it has an
   item.
4. A place that does not answer stops nothing. It shows when it is known.

## The parts

| Part | Where | What it is |
|---|---|---|
| Section | `FileInfo::section` | An id, a title and an order. Null for a normal file |
| Space | `FileInfo::total` and `free` | The total and the free bytes, if the item has them. The tile then has a space bar |
| Place | `FileInfo::place` | The item belongs to the system. No command moves, renames or removes it, and a drag makes a link |
| Kind of place | `FolderView::Kind` | Each kind has its own list, with its columns, its view and its order |
| Contents | `Files::computer()` | What is known now. `placesChanged()` tells when more is known, and `FileTable::set()` finds the difference |
| Sections | `Cells`, `FileTable`, `FileList` | Headers that open and close, in each view. Each section is a small `Cells` at its own place |
| Disks | `src/kde/disks.*` | Solid in its own thread: labels, icons, mount and eject |

The view, the order and the columns are remembered for each kind of place, not
for each folder.

"Group by" for normal folders uses the same sections. There, `FileTable` makes the
section from a column. It is a later step.

## Where the facts come from on Linux

| Item | Source |
|---|---|
| Personal folders | The XDG user folders. We choose which of them show: not Templates and not Public |
| Disks, USB disks, optical disks | Solid, a public library of KDE Frameworks. It also tells when a device comes or goes |
| Network disks that are mounted | Solid, or the mount table |
| Total and free space | A task for each disk, so that one disk cannot stop the others |
| Name, icon, type | The label and the icon of the device. If it has no label, its size: "1.8 TB drive" |

A disk that is not mounted shows too. Open mounts it. Solid marks devices that the
user must not see, and we leave these out.

The title and the order of the sections are ours: "Folders", "Devices and drives",
"Network locations". They are in one table in `src/kde/`.

## Measured on Windows

Window 1086 x 633. Positions are from the left of the file area (x 227) and from
the top of the section.

| Item | Value |
|---|---|
| Views | All eight. First view: Tiles |
| Columns | Name 160, Type 200, Total Size 128, Free Space 128 |
| Groups | By type, and by name in each group |
| Section header | 27 high. Arrow at x 4, title at x 19, "Folders (7)". Then a line to 7 before the right edge |
| Line of the header | dark `#2b2b2b`, light `#e5e5e5` |
| Header, hover | dark `#4d4d4d`, light `#e5f3ff` |
| Header, chosen | 1 px edge: dark `#626262`, light `#99d1ff`. All items of the section are selected |
| Left and Right keys on a header | Close and open the section |
| Tile | 250 x 52, one each 254 x 56. The first is at x 14, and 28 below the top of the header |
| Tile, selected | dark `#777777` with an edge of `#3c3c3c`, light `#cce8ff` with an edge of `#99d1ff` |
| Text of a tile | At x 55. A disk has the name, the bar and "703 GB free of 1.81 TB". A folder has only its name |
| Space bar | 189 x 13. Edge `#bcbcbc`, used `#26a0da`, free `#e6e6e6`. The same in dark and light mode |
| Space bar, almost full | Used `#da2626`. We saw red at 91% and blue at 67%. We use 90% |
| Second line of a disk | dark `#dedede`, light `#6d6d6d` |
| Status bar | "11 items", then "1 item selected". No view button is on in Tiles |

The menu of a disk, without the entries of other programs: Open, Open in new
window, Pin to Quick access, Format, Copy, Create shortcut, Rename, Properties.
The menu of the empty part: View, Sort by, Group by, Refresh, Paste, Paste
shortcut, Undo, Add a network location, Properties.

A section is its header, 1 px, its items and 3 px. The positions of the headers are
in the test `sectionsOfWindows`, for seven views. In List the sections are beside
each other, each as wide as its longest name or its title, and they have no arrow.

A file in a closed section is never selected, but for a chosen header: then all
files of the section are selected, and the header shows it.

A disk that is not mounted is pale and says "Not mounted". An optical drive without
a disc says "No disc" (`FileInfo::note`). See `linux-and-windows.md`.

## Not there yet

- "Group by" for normal folders.
- Rename and Format of a disk, and "Add a network location".
- A disk that is mounted at a different place than `/media`, `/run/media` or `/mnt`.

## Order of the work

All five steps are done.

1. `kindOf`, sections and space in the interface, with tests that use files in
   memory.
2. Section headers in `FileList`, in Details first.
3. Tiles, with the space bar.
4. The facts from Solid, with mount, eject and changes while the window is open.
5. Quick access on the same path. The special page goes away.
