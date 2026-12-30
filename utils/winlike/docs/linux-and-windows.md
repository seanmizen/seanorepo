# Where Linux and Windows differ

Parity with Windows is the first aim. This page lists the places where Linux works
differently, and what we do there. Add a row when you find one. The measured
details stay in `spec.md`.

**Reason** is one of these:

- **Linux**: the system works differently, so we cannot do the same.
- **Choice**: we can do the same, and we chose not to.
- **For now**: we want the same, and it is not built.

## Disks

| Subject | Windows | Ours | Reason |
|---|---|---|---|
| A disk that is not mounted | Rare. Windows gives most disks a letter at once | Pale, with "Not mounted". Open mounts it | Linux |
| Names of disks | A label and a letter, `Data (D:)` | The label only. The system disk is "File system" | Linux |
| Where a disk is | `D:\` | A folder, for example `/media/name/Films` | Linux |
| Swap and start partitions | Hidden | Hidden | Same |
| Raw devices | Not in Explorer | `/dev` opens from the address bar. This PC does not list it | Choice |
| Disks mounted at other places, such as `/data` | Shown | Not in This PC. The folder opens as normal | For now |

This PC does not list `/dev` because most entries there are not disks (terminals,
random numbers, sound). A disk there is one long file of raw bytes, not a folder.
The useful part of it is the disks that are not mounted, and This PC shows those.

## Files

| Subject | Windows | Ours | Reason |
|---|---|---|---|
| Hidden files | An attribute | A name that starts with a dot | Linux |
| Permissions of a file | Only in Properties | Columns for Permissions (`-rwxr-xr-x`) and Group too. They are off at first | Linux |
| Types in the New menu | Each program adds its own | Text Document, and the files in the Templates folder of the user | Linux |
| Many files that are `x (1)` to `x (3)`, renamed to `x` | One keeps its name | All get new numbers | Choice |
| Keep both files | In a second window | In the first window | Choice |
| Questions during a copy | At the end of the copy | When the copy comes to the file | For now |
| Recycle Bin on the desktop | A special icon. Desktop icon settings shows or hides it | A normal link. The menu of the taskbar makes or deletes it | Choice |
| Type of a file in the Content view | Only for some types. Others have authors or a length there | For each file | For now |
| Name of a type | From the program that opens it: "Microsoft Excel Worksheet" | From the list of Linux: "Excel 2007 spreadsheet" | Linux |
| A file with no extension | "File", with an empty page | Linux reads its start, and shows the type | Linux |
| Thumbnail of a folder | Shows some files in it | A plain folder | For now |
| Thumbnails on the network | On by default | Off. The option is in Options, View | Choice |
| Undo of Restore | Yes | No | For now |
| Icon of an empty bin | Different from a full one | The same | For now |
| New, Shortcut | A wizard with two pages and Browse | One question for the location | Choice |

## Mouse

| Subject | Windows | Ours | Reason |
|---|---|---|---|
| Pointer when a drop does nothing | Arrow | KWin shows a forbidden sign | Linux |
| Pointer of a drag that moves, copies or links | Arrow | Arrow, from our theme in `pointers/`. The same names have the arrow in all programs, for example `cursor: move` on a web page. Windows shows four arrows there | Linux |
| Pointer while a title bar moves | Arrow | A closed hand, from KWin | For now |
| Drop on the desktop | Moves or copies | KDE asks: move, copy or link | Linux |

## Search

| Subject | Windows | Ours | Reason |
|---|---|---|---|
| Text matches | No list of the lines | A pane below the names shows them | Choice |
