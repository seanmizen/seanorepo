# Feature research: other explorers and Windows Explorer

This page compares our Explorer with other file explorers and with Windows 10
Explorer. We read the web pages and our code on 2026-12-29. We did not run the
other programs. Nothing here is a decision: Sean chooses.

## 1. Summary

- **Our largest gap is daily work with files, not hidden features.** You cannot
  drag files to copy or move them. F2 renames only one file. There is no "New"
  menu, no thumbnail and no Recycle Bin.
- **Few commands do most of the work.** Microsoft measured Windows 7: ten commands
  were 81.8% of the use. The context menu gave 54.5% of the commands and the
  keyboard 32.2% [W1]. Copy, move, rename and delete were half of all commands [W2].
- **Most "secret tricks" of the lists are normal keys and options.** The good ones
  are Tab during a rename, the filter in a column header, the drag with the right
  button, `cmd` in the address bar, and the search words `size:` and `date:`.
- **The other explorers agree on four additions:** two panes, tabs, a filter for the
  open folder, and a rename tool for many files.
- **Three rows of the checklist do not agree with the code or with KDE.** See "What
  the code shows".

### How we chose the explorers

We took the explorers of the large desktops, two with a different idea (two panes
as the main design), two free ones for Windows, and one for the terminal.

| Explorer | Why | What it does best |
|---|---|---|
| Dolphin | KDE. It uses the same file library as ours | Split view, filter bar, terminal panel, group in each view [F1] [F2] [F3] |
| GNOME Files | The default of Ubuntu and Fedora | Preview with the Space key, templates [F4] [F5] |
| Nemo | Linux Mint. Many users come from Windows | Own menu actions with keys, preview pane, second pane [F6] |
| Thunar | Xfce | Rename tool, own actions, check after a copy, split view [F7] [F8] [F9] |
| PCManFM-Qt | LXQt. It uses Qt too | Filter bar that opens when you type, split view, settings for each folder [F10] |
| Krusader | Two panes | Compare and synchronise folders, queue for jobs, disk use [F11] |
| Double Commander | Two panes, on all systems | Rename tool with masks, synchronise folders [F12] [F13] |
| SpaceFM | A design with up to four panels | A list of tasks with pause and queue [F14] |
| Files | Windows, new design | Tags, command palette, folder sizes, Git [F15] |
| Explorer++ | Windows, small | Filter, split and merge files, colours [F16] |
| yazi | Terminal, for ideas only | Preview that scrolls, search with the same tools as ours [F17] |

### What users praise and miss

- GNOME Files dropped "type to find", split view and templates in 2012 [U1]. An
  article of 2014 says that almost all users disliked the loss of "type to find" [U2].
  Lesson: a letter must go to a file, and must not start a search.
- KDE users asked for a preview with the Space key [U3]. Dolphin has none that we
  found.
- Windows users asked Microsoft for the "Up" button, for Cut, Copy and Paste on the
  screen, and for more keys [W1].

We found few new user opinions. Reddit and the forums did not open for us.

### What the code shows

| The checklist says | The code says |
|---|---|
| Rename: Done | Only for one file. With two selected files, F2 is off (`mainwindow.cpp`, command `rename`). The dialog for many files exists, but only the text results use it |
| Back, Forward: Done | The side buttons of the mouse work only on the address row (`addressrow.cpp`). No code handles them on the files |
| Redo: KIO cannot do it | KIO can do it from version 6.17 [F18]. Debian 13 has 6.13, so it must wait |

Also not in the checklist: files that you cut do not become pale, and F11 does
nothing. The hover text of a file shows only a name that does not fit. A letter key
selects a file: that is the default of Qt, and we did not run it.

## 2. Windows features

**Have:** Yes, Part, No, or Work (a ticket is open now). We read this from the code.
**Effort:** S is hours, M is about a day, L is more. It is an estimate.
**Source:** a code in brackets is a link at the end of the page. O is an official
page, L is only an article, and M is our memory. Check M on Windows first.

### Files and drags

| Feature | How you reach it | Have | Worth | Effort | Source |
|---|---|---|---|---|---|
| Drag files: move on one disk, copy to a different disk | Drag | No | High | L | L [L1] |
| Force copy, move or shortcut | Ctrl, Shift, or Alt with a drag | No | High | S, after the drag | O [W3] |
| Menu at the end of a drag | Drag with the right button | No | High | S, after the drag | L [L1] |
| Open a folder during a drag | Hold the files on it | No | Medium | S, after the drag | M |
| Rename, then go to the next file | Tab, or Shift+Tab, in the name | No | High | S | L [L2] |
| One name for many files: "Trip (1)", "Trip (2)" | Select them, F2 | No | High | M | L [L3] [L4] |
| New file from a type | New menu | No | High | M | M |
| Paste shortcut, Create shortcut | Menus | No | Medium | S | M |
| Send to | Context menu. The folder is `shell:sendto` | No | Medium | M | L [L5] |
| Copy to, Move to | Home tab | No | Medium | S | O [W1] |
| Copy as path | Shift and right click | Yes | - | - | L [L6] |
| Undo | Ctrl+Z | Yes | - | - | O [W3] |
| Redo | Ctrl+Y | No | Medium | S, but needs KIO 6.17 | O [W3] |
| One window for all copies: pause, speed, time | It opens by itself | Part: the desktop shows the job | High | M | O [W2] |
| Conflict of names: compare, keep both | It opens by itself. "Keep both" is in "Compare info" | Part: the window of KDE | High | M | O [W4] [W5] |
| Recycle Bin: open, restore, empty | Desktop | No | High | M | M |
| Previous versions | Properties | No | Low | L | L [L7] |
| Check boxes on the items | View tab, or Folder Options | No | Medium | S | L [L8] |
| Pale icon for a file that you cut | Ctrl+X | No | Medium | S | M |

### Views and panes

| Feature | How you reach it | Have | Worth | Effort | Source |
|---|---|---|---|---|---|
| Eight views, and Ctrl with the wheel | View menu, Ctrl+Shift+1 to 8 | Work | High | - | O [W3] |
| Thumbnails for pictures, video and PDF | Large views | No | High | M | L [L9] |
| Preview pane | Alt+P | Work | High | L | O [W3] |
| Details pane | Alt+Shift+P | Planned | Medium | M | O [W3] |
| Group by | View tab, context menu | No. Sections come with This PC | High | M | L [L10] |
| Filter in a column header | Arrow in the header, Details view | No | High | M | L [L11] |
| Make all columns fit | Ctrl and + on the number pad | Part: menu only | Low | S | O [W3] |
| Sort by two columns | Shift and click on a header | No | Low | S | M |
| Five folder templates | Properties, Customise | No | Low | M | L [L9] [L6] |
| "Apply to folders" | Folder Options, View | No. One view for all folders | Low | S | L [L9] |
| Full screen | F11 | No | Medium | S | O [W3], see "Conflicts" |
| Hover text: type, size, date | Hold the pointer on a file | Part: only a long name | Medium | S | M |
| Colour, icon and text for a folder | `desktop.ini` | No | Low | M | O [W6] |

### Navigation pane, address bar, windows

| Feature | How you reach it | Have | Worth | Effort | Source |
|---|---|---|---|---|---|
| Pins in Quick access | Context menu, drag | Yes | - | - | L [L12] |
| Frequent folders and recent files | Quick access page | No. The checklist drops frequent places | Medium | M | L [L12] |
| Turn them off, and clear them | Folder Options, General | No | High, if we build the row above | S | L [L13] |
| Pane goes to the open folder | "Expand to open folder" | No | Medium | S | L [L9] |
| All folders: Recycle Bin, Control Panel | "Show all folders" | No | Low | M | L [L9] |
| Libraries | Navigation pane option | No | Never | L | L [L4] |
| A program in this folder: `cmd` | Address bar | No | Medium | S | L [L14] |
| Names of folders: `shell:downloads`, `%APPDATA%` | Address bar | No. `~` works | Low | S | L [L5] |
| A web address | Address bar | No | Never | S | L [L15] |
| Full path in the title | Folder Options | No | Medium | S | L [L13] |
| Side buttons of the mouse | Back, Forward | Part: address row only | High | S | M |
| Open more of the tree | `*`, or Ctrl+Shift+E | No | Low | S | O [W3] |
| Terminal here | File menu, Shift and right click | Yes | - | - | L [L14] |
| Administrator window | A command prompt trick | No | Never | - | L [L16] |

### Search

Today, all words must be in the name. `*` and `?` work.

| Feature | How you reach it | Have | Worth | Effort | Source |
|---|---|---|---|---|---|
| `size:>500`, and words such as `size:large` | Search box | No | High | M | O [W7], L [L17] |
| `date:`, with `>`, `<`, `..` and "last week" | Search box | No | High | M | O [W7] |
| `kind:` for a group of types | Search box | No | High | S | O [W7] |
| Exact words in quotes, `NOT`, `OR` | Search box | No | Medium | S | O [W7] |
| `ext:`, `type:`, `name:` | Search box | No. `*.pdf` works | Medium | S | M |
| `artist:`, `camera:` and other facts | Search box | No | Low | L | O [W7] |
| Search tab: the same filters as buttons | It opens with a search | No | Medium | M, with the ribbon | L [L4] |
| Old searches, and "save search" | Search box, Search tab | No | Low | M | M |

### Folder Options, one by one

Article [L13] shows most of these. The others are from memory.

| Option | Have | Worth |
|---|---|---|
| Open to Quick access or This PC | No: always This PC | High |
| One click opens a file | No | Medium |
| Each folder in its own window | No | Never |
| Hidden files, extensions | Yes | - |
| Protected system files | No | Never: Linux has no such mark |
| Always icons, never thumbnails | No thumbnails yet | Medium, with thumbnails |
| Full path in the title | No | Medium |
| Hide empty drives | No | Medium, with This PC |
| Check boxes | No | Medium |
| Pane goes to the open folder | No | Medium |
| Open the last folders at login | No | Low: the desktop can do it |
| Each window in its own process | Not necessary | Never as an option |
| Show compressed files in colour | No | Never |
| Letter keys select or search | Select | Never as an option |
| Sharing Wizard, sync adverts | No | Never |

### Dead, wrong or not useful

| Trick | Why |
|---|---|
| "God Mode" | A folder of Control Panel links [L18]. Linux has no such list |
| "Invisible" folder: Alt+255 as the name [L19] | It hides nothing. It confuses the user |
| "Search for Size: Empty finds empty folders" [L6] | A second article says that "Empty" means files of 0 KB [L17] |
| Homegroup, Fax, Libraries, Burn | Old. Few computers need them |
| Registry changes for speed or drag defaults | They repair Windows faults that we do not have (from memory) |

**Conflicts between sources**

- Microsoft's list of keys is now for Windows 10 and 11 together. It has tabs, which
  Windows 10 does not have. It says that F11 makes the window large [W3]. We
  remember full screen. Measure it.
- The official page for search words is for an old version of Windows Search [W7].
  Newer versions can use other `kind:` words. Test each word on Windows 10.
- Many good lists are not from Microsoft. The search engine gave no Ghacks page that
  fits, and TenForums refused our program.
- Many sites change the date of an old article. We give the first date that the page
  shows, and the text can be newer.

## 3. Features that only others have

"Only others" means that Windows 10 Explorer does not have it.

| Feature | Who | Have | Worth | Effort | Source |
|---|---|---|---|---|---|
| Filter for the open folder: type, and the list becomes short | Dolphin, PCManFM-Qt, Files, Krusader | No | High | S | [F2] [F10] [F15] |
| Tabs, and open a closed tab again | Almost all | No, but ready | High, later | M | [F1] [F15] |
| Two panes in one window | Dolphin, Nemo, Thunar, Files and others | No | Medium | M, after tabs | [F1] [F6] [F15] |
| Rename tool: numbers, replace, upper case, preview of the result | Thunar, Double Commander | No | Medium | L | [F7] [F12] |
| Large preview with the Space key | GNOME Files | No | Medium | S, after the preview pane | [F4] |
| New file from your own templates | GNOME Files, Dolphin | No | High, with the New menu | S | [F5] |
| Own entries in the context menu | Nemo, Thunar, Dolphin | Part: we show those of KDE | Low | M | [F6] [F8] |
| Terminal panel in the window | Dolphin, Files | No | Low | L | [F3] [F15] |
| Folder sizes in the list | Files | No | Medium | M | [F15] |
| Check of a copy, byte by byte | Thunar | No | Low | M | [F9] |
| Compare and synchronise two folders | Krusader, Double Commander | No | Low | L | [F11] [F13] |
| Queue for copies | Krusader, SpaceFM | No | Medium | M | [F11] [F14] |
| Search for a command by its name | Files | No | Medium | S: our commands are in one list | [F15] |
| Change each key | Files, Thunar, Nemo | No | Medium | M | [F15] [F9] [F6] |
| Smart extract: one item here, many in a folder | Files | Not checked: Ark does it | Medium | S | [F15] |
| Tags and colours | Files, Dolphin | No | Low | L | [F15] [F3] |
| Git status and branches | Files | No | Low | L | [F15] |
| Checksums | Files | Part: we use the Properties of KDE | - | - | [F15] |
| Double click on the empty part goes up | Files | No | Never | S | [F15] |
| Pictures behind the files | Files | No | Never | M | [F15] |

## 4. What we recommend, in order

Parity comes first. The eight views, the preview pane and This PC have a ticket, so
they are not in this list.

1. **Drag files,** with Ctrl, Shift, Alt and the menu of the right button. It is the
   largest gap. A user of Windows does it on the first day.
2. **Rename as Windows does it.** Tab goes to the next file, and F2 works for many
   files. Small work, used often.
3. **The New menu,** with the templates of the user. Without it, you cannot make a
   text file.
4. **Recycle Bin:** open, restore, empty. We delete to it, but we cannot show it.
5. **Copies and conflicts.** Look at the windows of KDE next to those of Windows.
   Then decide if we make our own. A wrong answer here loses files.
6. **Thumbnails.** The large views have little use without them.
7. **The small keys and hints:** side buttons of the mouse, pale cut files, F11, the
   hover text, Ctrl and +. Each one is small. Together, they make the difference
   between "almost" and "the same".
8. **Group by, and the filter in the column header.** This PC brings the sections.
   Both help in a large Downloads folder.
9. **Search words:** `size:`, `date:`, `kind:`, quotes, `NOT`. Our search is fast
   already. These words make it exact.
10. **One page of folder options:** open to, one click, check boxes, full path in the
    title, pane follows the folder. No other options.
11. **Shortcuts and Send to:** Create shortcut, Paste shortcut, Copy to, Move to. Put
    them in the ribbon first. The context menu must stay short.
12. **A program from the address bar.** `cmd` opens the terminal here.
13. **A filter for the open folder.** This is the best idea from the others. It needs
    a key that Windows does not use. A letter alone must still select a file.
14. **Preview with the Space key.** It is cheap after the preview pane. But in Windows,
    Space selects the current file. Thus it must be off at first, or use a different
    key.
15. **Search for a command by its name.** Our commands are in one list already. The
    ribbon and the toolbar can stay small.

Tabs, and then two panes, come after this list. The code is ready for tabs.

## 5. What to leave out on purpose

| Feature | Why |
|---|---|
| Libraries, Homegroup, Fax, Burn | Windows leaves them behind too |
| God Mode, administrator window | Linux does this in a different and safer way |
| Folder templates that change by themselves | Users ask how to turn them off [L6]. One choice for each kind of place is better |
| Each window in its own process, as an option | A repair for a Windows fault |
| Sync adverts, Sharing Wizard | No use for the user |
| Tags and Git | They need a store or a program. They are not parity |
| Synchronise folders, FTP tools, disk use | Separate programs do it better |
| An editor for menu entries | Less is more. KDE entries come by themselves |
| Double click on the empty part goes up, pictures behind the files | Surprises, or decoration |

## 6. Sources

The year is the year of the article, where the page gives it.

Windows, official:
[W1] <https://learn.microsoft.com/en-us/archive/blogs/b8/improvements-in-windows-explorer> ·
[W2] <https://learn.microsoft.com/en-us/archive/blogs/b8/improving-our-file-management-basics-copy-move-rename-and-delete> ·
[W3] <https://support.microsoft.com/en-us/help/12445/windows-keyboard-shortcuts> ·
[W4] <https://learn.microsoft.com/en-us/archive/blogs/b8/designing-the-windows-8-file-name-collision-experience> ·
[W5] <https://devblogs.microsoft.com/oldnewthing/20190604-00/?p=102539> ·
[W6] <https://learn.microsoft.com/en-us/windows/win32/shell/how-to-customize-folders-with-desktop-ini> ·
[W7] <https://learn.microsoft.com/en-us/windows/win32/lwef/-search-2x-wds-aqsreference>

Windows, articles:
[L1] Winaero 2014 <https://winaero.com/how-to-show-what-action-will-happen-when-selected-items-are-dragged-in-file-explorer> ·
[L2] Winaero 2015 <https://winaero.com/rename-files-consecutively-with-tab-key-in-file-explorer> ·
[L3] Digital Citizen 2020 <https://www.digitalcitizen.life/how-quickly-rename-multiple-files-using-windows-shortcuts-features/> ·
[L4] Windows Central 2020 <https://windowscentral.com/how-get-most-out-file-explorer-windows-10> ·
[L5] Winaero 2014 <https://winaero.com/list-of-shell-commands-in-windows-10/> ·
[L6] MakeUseOf 2016 <https://www.makeuseof.com/tag/8-nifty-windows-folder-tricks-know/> ·
[L7] How-To Geek 2011 <https://www.howtogeek.com/56891/use-windows-7s-previous-versions-to-go-back-in-time-and-save-your-files/> ·
[L8] Winaero 2017 <https://winaero.com/check-boxes-file-explorer-windows-10> ·
[L9] How-To Geek 2016 <https://www.howtogeek.com/284558/how-to-customize-folder-view-settings-in-windows/> ·
[L10] TechRepublic 2015 <https://www.techrepublic.com/article/take-advantage-of-the-group-by-command-in-windows-10s-file-explorer/> ·
[L11] TechRepublic 2015 <https://www.techrepublic.com/article/quickly-find-the-files-you-need-with-the-filter-feature-in-windows-10s-file-explorer/> ·
[L12] Windows Central 2020 <https://www.windowscentral.com/how-use-quick-access-file-explorer-windows-10> ·
[L13] Digital Citizen 2019 <https://digitalcitizen.life/how-improve-windows-explorer-using-folder-options> ·
[L14] How-To Geek 2017 <https://www.howtogeek.com/235101/10-ways-to-open-the-command-prompt-in-windows-10/> ·
[L15] a search result only, not read on its page ·
[L16] a copy of a How-To Geek list, 2023 <https://malwaretips.com/threads/htg-10-windows-file-explorer-features-you-should-be-using.120496/> ·
[L17] How-To Geek 2011 <https://www.howtogeek.com/73065/learn-the-advanced-search-operators-in-windows-7/> ·
[L18] How-To Geek 2019 <https://www.howtogeek.com/402458/enable-god-mode-in-windows-10/> ·
[L19] MakeUseOf 2023 <https://www.makeuseof.com/cool-folder-tips-windows/>.
Also read: Gizmodo 2018 <https://gizmodo.com/20-slick-tips-and-tricks-for-keeping-your-windows-machi-1826790443>

Other explorers:
[F1] <https://docs.kde.org/trunk_kf6/en/dolphin/dolphin/command-reference.html> ·
[F2] <https://docs.kde.org/trunk_kf6/en/dolphin/dolphin/quick-tips.html> ·
[F3] <https://docs.kde.org/trunk_kf6/en/dolphin/dolphin/panels.html> ·
[F4] <https://help.gnome.org/users/gnome-help/stable/files-preview.html.en> ·
[F5] <https://help.gnome.org/users/gnome-help/stable/files-templates.html.en> ·
[F6] <https://github.com/linuxmint/nemo/blob/master/debian/changelog> ·
[F7] <https://docs.xfce.org/xfce/thunar/bulk-renamer/start> ·
[F8] <https://docs.xfce.org/xfce/thunar/custom-actions> ·
[F9] <https://github.com/xfce-mirror/thunar/blob/master/NEWS> ·
[F10] <https://github.com/lxqt/pcmanfm-qt/blob/master/CHANGELOG> ·
[F11] <https://docs.kde.org/trunk_kf6/en/krusader/krusader/features.html> ·
[F12] <https://doublecmd.github.io/doc/en/multirename.html> ·
[F13] <https://doublecmd.github.io/doc/en/syncdirs.html> ·
[F14] <https://ignorantguru.github.io/spacefm/spacefm-manual-en.html> ·
[F15] <https://files.community/> ·
[F16] <https://explorerplusplus.readthedocs.io/en/latest/> ·
[F17] <https://yazi-rs.github.io/features> ·
[F18] <https://api.kde.org/kio-fileundomanager.html>

Users:
[U1] <https://www.omgubuntu.co.uk/2012/07/is-the-new-nautilus-a-step-in-the-direction-poll> ·
[U2] <https://www.omgubuntu.co.uk/2014/01/ubuntu-14-04-nautilus-type-ahead-patch/amp> ·
[U3] <https://bugs.kde.org/show_bug.cgi?id=272539>
