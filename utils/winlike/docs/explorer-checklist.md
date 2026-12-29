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
useful Home items. Share items go into the context menu.

Sources: **S** = seen on a real Windows 10 for this list. **M** = from memory,
and to be checked before we call the list complete.

## Quick access toolbar and title bar (S)

| Item | Status | Note |
|---|---|---|
| Folder icon (window menu, double-click closes) | Planned | |
| Properties | Planned | |
| New folder | Planned | |
| Customise menu | Decide | |
| Minimise ribbon, Help | Planned / Dropped | Ctrl+F1 minimises. There is no help site |

## File menu (M)

| Item | Status | Note |
|---|---|---|
| Open new window | Planned | Ctrl+N |
| Open Windows PowerShell | Moved | "Open in terminal" in the context menu |
| Change folder and search options | Planned | A small options window |
| Help, About Windows | Dropped | |
| Close | Planned | Alt+F4, Ctrl+W |
| Frequent places | Dropped | Quick access has the same places |

## Home tab (S)

| Group | Item | Status | Note |
|---|---|---|---|
| Clipboard | Pin to Quick access | Planned | |
| Clipboard | Copy, Paste, Cut | Planned | |
| Clipboard | Copy path | Planned | |
| Clipboard | Paste shortcut | Planned | Makes a symbolic link |
| Organise | Move to, Copy to | Planned | |
| Organise | Delete (menu: recycle, delete permanently, show confirmation) | Planned | |
| Organise | Rename | Planned | F2 |
| New | New folder | Planned | Ctrl+Shift+N |
| New | New item | Planned | |
| New | Easy access | Dropped | Windows features only |
| Open | Properties | Planned | Alt+Enter |
| Open | Open (menu: Open with) | Planned | |
| Open | Edit | Decide | |
| Open | History | Dropped | Needs a file history service |
| Select | Select all, Select none, Invert selection | Planned | |

## Share tab (S)

| Group | Item | Status | Note |
|---|---|---|---|
| Send | Share, Email | Moved | Context menu |
| Send | Zip | Moved | Context menu, "Compress" |
| Send | Burn to disc, Print, Fax | Dropped | |
| Share with | Specific people, Remove access | Decide | Needs Samba |
| | Advanced security | Moved | Permissions page in Properties |

## View tab (S)

| Group | Item | Status | Note |
|---|---|---|---|
| Panes | Navigation pane (menu) | Planned | |
| Panes | Preview pane, Details pane | Planned | |
| Layout | Extra large, Large, Medium-sized, Small icons | Planned | Also Ctrl+wheel |
| Layout | List, Details, Tiles, Content | Planned | |
| Current view | Sort by | Planned | |
| Current view | Group by | Planned | |
| Current view | Add columns, Size all columns to fit | Planned | |
| Show/hide | Item check boxes | Decide | |
| Show/hide | File name extensions | Planned | Linux uses the extension too |
| Show/hide | Hidden items | Planned | |
| Show/hide | Hide selected items | Decide | Linux hides by name (`.name`) |
| | Options | Planned | |

## Tabs that appear for some folders (M)

| Tab | Status | Note |
|---|---|---|
| Computer (in This PC): open settings, map network drive, uninstall | Decide | |
| Search Tools: kind, size, date, recent searches, save search | Decide | |
| Drive Tools: eject, format, clean up, optimise | Decide | Eject is necessary |
| Recycle Bin Tools: empty, restore | Planned | |
| Compressed Folder Tools: extract all | Moved | Context menu |
| Picture Tools: rotate, slide show, set as background | Decide | |
| Music, Video, Application, Shortcut Tools | Decide | |

## Address row (S)

| Item | Status |
|---|---|
| Back, Forward, Recent locations, Up | Done |
| Folder names, chevrons, folder menus | Done |
| Text state, suggestions, history | Done |
| Refresh | Done |
| Drag the divider | Done |
| Search box: focus, text | Done |
| Search box: results | Planned |

## Context menus (M)

| Menu | Items | Status |
|---|---|---|
| Address bar | Copy address, Edit address, Delete history | Done |
| File | Open, Open with, Send to, Cut, Copy, Create shortcut, Delete, Rename, Properties | Planned |
| Folder background | View, Sort by, Group by, Refresh, Paste, Undo, New, Properties | Planned |
| Column header | Choose columns, size to fit | Planned |
