---
paths:
  - "utils/winlike/**"
---

# winlike

## The Explorer keeps file access apart from the interface

The Explorer must be able to move to Windows. Sean calls this rule gospel. It
has no exceptions. Read it before you change `utils/winlike/explorer/`.

| Directory | Contains | Can use |
|---|---|---|
| `explorer/src/ui/` | Windows, panes, menus, drawing, models | Qt only, and `src/files/` |
| `explorer/src/files/` | The interface to files and to the desktop, and plain data types | Qt Core and Gui, and `QWidget` as a parent for dialogs |
| `explorer/src/kde/` | The implementation for Linux | KIO, all KDE Frameworks, Linux paths |

- `src/ui/` never includes a KDE header, and never names a KDE class (`KIO::`,
  `KFileItem`, `KDirModel`, ...).
- `src/ui/` never reads or changes a file itself: no `QFile`, `QDir`,
  `QFileInfo`, `QStorageInfo`, `QStandardPaths` or `QProcess`.
- `src/ui/` never contains a path rule: no `/home`, no `/mnt`, no `smb://`, no
  drive letter, no test for a leading `/`. The interface parses and shows paths.
- Clipboard files, the bin, undo, "Open with", the menu entries of other
  programs, Properties, the terminal and the window shadow are also behind the
  interface. Windows does each one differently.
- A new feature starts with the interface. Ask: can Windows do this with its
  own functions? If not, change the interface.
- Only `main.cpp` and the tests choose an implementation.
- `src/files/` has no `#ifdef` for a platform.

The build enforces the rule: the interface library does not link KDE, and the
`boundary` test fails on a forbidden include, class or path. Never weaken that
test to make a change pass.

Until the refactor is on `main`, some code still breaks the rule. Do not add
more. Do not merge an Explorer branch that does not follow it.
