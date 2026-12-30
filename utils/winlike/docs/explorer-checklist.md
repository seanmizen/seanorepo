# Explorer checklist

Each ribbon and menu item of Windows 10 Explorer, and what our Explorer does
with it. When no item is "Planned", our Explorer is complete.

| Status | Meaning |
|---|---|
| Done | It works, and a test covers it |
| Planned | We will build it |
| Moved | We will build it in a different place |
| Dropped | We decided not to build it. The note gives the reason |
| Decide | Sean must decide |

Our ribbon has one tab, open by default. View items come first, then the
useful Home items. Share items go into the context menu. The commands work
from the keyboard and the menus now. The ribbon itself is not there yet.

Sources: **S** = seen on a real Windows 10 for this list. **M** = from memory,
and to be checked before we call the list complete.

## Quick access toolbar and title bar (S)

| Item | Status | Note |
|---|---|---|
| Folder icon (window menu, double-click closes) | Planned | It works, but no test covers it |
| Properties | Done | |
| New folder | Done | |
| Customise menu (M) | Done | Undo, Delete, Properties, New folder, Rename. "More commands..." opens the Options window, which has all commands |
| Customise menu: Redo | Planned | KIO cannot do it |
| Customise menu: Show below the Ribbon, Minimise the Ribbon | Planned | With the ribbon |
| Minimise ribbon, Help | Planned / Dropped | Ctrl+F1 minimises. There is no help site |

## File menu (M)

| Item | Status | Note |
|---|---|---|
| Open new window | Planned | Ctrl+N. It works, but no test covers it |
| Open Windows PowerShell | Moved | "Open in Terminal" in the context menu. No test covers it |
| Change folder and search options | Planned | The window exists, without these options |
| Help, About Windows | Dropped | |
| Close | Planned | Alt+F4, Ctrl+W |
| Frequent places | Dropped | Quick access has the same places |

## Home tab (S)

| Group | Item | Status | Note |
|---|---|---|---|
| Clipboard | Pin to Quick access | Planned | The command is ready |
| Clipboard | Copy, Paste, Cut | Done | |
| Clipboard | Copy path | Done | |
| Clipboard | Paste shortcut | Planned | Makes a symbolic link |
| Organise | Move to, Copy to | Planned | |
| Organise | Delete (menu: recycle, delete permanently, show confirmation) | Planned | |
| Organise | Rename | Done | F2, for many files too. Tab goes to the next file |
| New | New folder | Done | Ctrl+Shift+N |
| New | New item | Done | In the menu of the empty part: Folder, Shortcut, Text Document, and the templates of the user |
| New | Easy access | Dropped | Windows features only |
| Open | Properties | Done | Alt+Enter |
| Open | Open (menu: Open with) | Planned | |
| Open | Edit | Planned | |
| Open | History | Dropped | Needs a file history service |
| Select | Select all, Select none, Invert selection | Done | |

## Share tab (S)

| Group | Item | Status | Note |
|---|---|---|---|
| Send | Share, Email | Moved | Context menu |
| Send | Zip | Done | Context menu, "Compress", from Ark |
| Send | Burn to disc, Print, Fax | Dropped | |
| Share with | Specific people, Remove access | Planned | Needs Samba |
| | Advanced security | Moved | Permissions page in Properties |

## View tab (S)

| Group | Item | Status | Note |
|---|---|---|---|
| Panes | Navigation pane (menu) | Planned | |
| Panes | Preview pane, Details pane | Planned | |
| Layout | Extra large, Large, Medium and Small icons, List, Details, Tiles, Content | Done | Context menu, Ctrl+Shift+1 to 8, Ctrl+wheel. The status bar has Details and Large icons. Folders and search results each keep their choice |
| Current view | Sort by | Done | Context menu now, ribbon later |
| Current view | Group by | Planned | |
| Current view | Add columns, Size all columns to fit | Planned | The commands are ready |
| Show/hide | Item check boxes | Planned | |
| Show/hide | File name extensions | Done | Linux uses the extension too |
| Show/hide | Hidden items | Done | |
| Show/hide | Hide selected items | Planned | Linux hides by name (`.name`) |
| | Options | Done | A window with one page, the toolbar. Folder options come later |

## Tabs that appear for some folders (M)

| Tab | Status | Note |
|---|---|---|
| Computer (in This PC): open settings, map network drive, uninstall | Planned | |
| Search Tools: kind, size, date, recent searches, save search | Planned | |
| Drive Tools: eject, format, clean up, optimise | Planned | Eject is necessary |
| Recycle Bin Tools: empty, restore | Done | In the menus. No ribbon tab yet |
| Compressed Folder Tools: extract all | Done | Context menu, "Extract", from Ark |
| Picture Tools: rotate, slide show, set as background | Planned | |
| Music, Video, Application, Shortcut Tools | Planned | |

## Address row (S)

| Item | Status |
|---|---|
| Back, Forward, Recent locations, Up | Done |
| Folder names, chevrons, folder menus | Done |
| Text state, suggestions, history | Done |
| Refresh | Done |
| Drag the divider | Done |
| Search box: focus, text | Done |
| Search box: names in this folder and its subfolders, one after the other | Done |
| Search box: text in files, in a second pane below the names (local folders, with ripgrep) | Done |
| Search box: the text results as a tree of folders and files, with counts | Done |
| Search: Stop, Esc, Back, Open file location | Done |
| Search: all eight views of the results, remembered | Done |
| Search: the other layouts | Planned |
| Drag the folder icon | Done |

## Context menus (M)

| Menu | Items | Status |
|---|---|---|
| Address bar | Copy address, Edit address, Delete history | Done |
| File | Open, Open in new window, Cut, Copy, Copy path (with Shift), Delete, Rename, Properties | Done |
| File | Open with, Compress, Extract, from KDE and other programs | Done |
| File | Send to, Create shortcut | Planned |
| Folder background | View, Sort by, Refresh, Paste, Undo, New folder, Properties | Done |
| Folder background | Group by, Paste shortcut, New item | Planned |
| Column header | Size to fit, columns, More... | Done |
| Navigation pane | Expand, Open in new window, Pin, Unpin, Copy, Properties | Done |
| File | Pin to Quick access, Unpin | Done |

## File list, navigation pane, status bar

| Item | Status |
|---|---|
| Details view: sort, select, rename, sizes in KB | Done |
| Details view: add, remove, move and resize columns, remembered | Done |
| Columns that need an indexer: Authors, Tags, Title and others | Planned |
| Drag of a place: makes a link or a pin | Done |
| Drag and drop of files | Done |
| Drag: scrolls at an edge, opens folders in the navigation pane, selects the new files | Done |
| Navigation pane: Quick access, This PC, Network, open and close folders | Done |
| Navigation pane: pin, unpin, change the order | Done |
| Navigation pane: options | Planned |
| This PC: folders | Done |
| This PC: drives with a free space bar, sections, all eight views | Done |
| This PC: disks that are not mounted, eject | Done |
| Status bar: number of items, selection, size | Done |
| Status bar: Details button | Done |
| Status bar: Large icons button | Done |
| Large icons: thumbnails | Done |
| Selection box, with Ctrl, Shift and scrolling at the edges | Done |

## Keyboard (S)

The shortcuts of the Microsoft guides for Windows 10, and the older list of Explorer.

| Keys | Status |
|---|---|
| Alt+D, Ctrl+L, F4 | Done |
| Alt+Left, Backspace, Alt+Right, Alt+Up | Done |
| Alt+Enter, F2, Delete, Ctrl+D, Shift+Delete | Done |
| Ctrl+C, Ctrl+X, Ctrl+V, Ctrl+Insert, Shift+Insert, Ctrl+Z, Ctrl+A | Done |
| Ctrl+E, Ctrl+F, F3 | Done |
| Ctrl+N, Ctrl+W, Ctrl+Shift+N | Done |
| Ctrl+Shift+1 to Ctrl+Shift+8, Ctrl and the wheel | Done |
| F5, Ctrl+R, Ctrl+F5 | Done |
| F6, Shift+F6, Tab, Shift+Tab | Done |
| F11: full screen | Done |
| Shift+F10 and the Menu key | Done |
| Ctrl and Plus of the number pad: all columns to fit | Done |
| Ctrl+Shift+E: open the tree to the open folder | Done |
| Shift, Ctrl and the arrows, Space, Home, End | Done |
| Plus and Minus of the number pad in the navigation pane | Done |
| Alt, F10: the ribbon | Planned, with the ribbon. F10 goes to the title bar now |
| Alt+P, Alt+Shift+P: preview pane, details pane | Planned, with the panes |
| Ctrl+T, Ctrl+Tab, Ctrl+Shift+Tab, Ctrl and a digit | Planned, with tabs. Windows 10 has none |
| Star of the number pad: open all below a folder | No. At the top it reads each disk and each network folder |
| Ctrl+Y: redo | No. KIO has no redo |
| Alt+Space: the window menu | No. KDE uses it for KRunner. Alt+F3 opens that menu |
| Windows key+E | Outside the Explorer. It belongs to the setup of the desktop |
