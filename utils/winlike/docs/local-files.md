# Local files: the design

This document says how the Explorer can read local folders itself. It covers only
the reading. Network folders, changes to files, the bin, undo and "Open with" stay
with KDE.

Step 1 is the name search. Step 2 is the list of an open folder, and it is a later
decision.

How we know each fact:

- **Source**: we read the source at the commits in the last section. Each link goes to
  the line.
- **Test**: we ran a small program in a container with Debian 13, Qt 6.8 and KDE
  Frameworks 6.13. The text says "tested".
- **Reading**: we read the code but did not run the case. The text says "by reading".

## What the other projects do

| Question | KDE (Dolphin, KIO) | GNOME (Files, GLib) | Thunar | PCManFM-Qt |
|---|---|---|---|---|
| Watch | [inotify][k-mask] on the folder, no open or close events | [inotify][g-mask], with unmount and end of write | GLib | GLib |
| Event queue overflows | [Writes a warning and leaves][k-over]. No new list | [Ignores it][g-over]: "there is not much we can do" | As GLib | As GLib |
| No more watches | [Warns][k-limit], then looks at the [time of the folder each 500 ms][k-stat] | Tries again [each 4 s][g-miss]. Files [does not tell the user][n-fail] | Writes a debug line | Writes a debug line |
| NFS | [Looks at the time][k-nfs] each 5 s. Not for SMB or FUSE | inotify, so it sees only local changes | As GLib | As GLib |
| Unmount | The watcher [has no code for the event][k-mask] (by reading) | Event from GLib. For other than local places, also [the mount list][n-mount] | [No action][t-unm] | [Loads again][l-unm], and uses the mount list if there is no watch |
| Joins events | 500 ms in the watcher, then [200 ms][k-200] in the lister | [800 ms][g-800] for each file. Pairs the two parts of a move in [10 ms][g-10] | [25 ms][t-25] more | Until [the last job ends][l-pend] |
| A download that grows | KDE reads that one file again each 500 ms | Files ignores ["changed"][n-chg] and waits for "changes done" | Each event of GLib | Each event of GLib |
| 10,000 new files | [Lists the full folder again][k-new], at most each 700 ms | One event for each file. The view waits [100 ms to 2 s][n-int], longer while it loads | One read for each file, on the main thread | One job for each group |
| First list and watch | [Watch first][k-first], then list | [Watch first][n-first] | At first watch, then list. On reload [the list starts first][t-first] | [Watch first][l-first] |
| Main thread | The disk work is in a thread. The sort is not | Asynchronous, [100 files][n-100] at a time | A job thread | A job thread |
| Read at first | [lstat, and stat for a link][k-lstat]. Type from the name | All fields that the view needs | Name and stat. The type comes later | All fields |
| Read later | Type from the contents, preview. At most [200 ms][d-200] in one block, near rows first | Type, count, preview. 10 jobs | Type, preview | Preview |
| Links in a search | KIO [does not enter them][k-rec] | [Does not enter them][n-nof] | [Does not enter them][t-nof] | - |
| The same folder two times | Lists it two times | Remembers [the id of each folder][n-seen] | Lists it two times | - |
| Mounts in a search | Enters all | Can stay on [local file systems][n-local] | Can leave out a remote start. Enters all below | - |
| Name that is not UTF-8 | U+FFFD in place of the bad bytes. The address is then wrong | Keeps the bytes. Shows ["(invalid encoding)"][g-inv] | As GLib | As GLib |
| Bidi and control characters | Shows them as they are | Shows them as they are | Shows them as they are | Shows them as they are |
| Rich text in names | Dolphin sets [plain text][d-plain] on its labels | Not checked | Not checked | Not checked |
| `.hidden` file | [Opens it on the main thread][k-hid], with no check of its kind | [Reads all of it][g-hid], with no check of its kind | As GLib | As GLib |

ripgrep and fd are not file explorers, but they show how to walk fast:

| Question | ripgrep (`ignore`), which fd also uses |
|---|---|
| Threads | One for each processor, [at most 12][r-12]. Each has a stack, and an idle thread [takes work from another][r-steal] |
| Order | Depth first. This keeps the list of open work short |
| Links | Does not enter them. If the user asks for it, it [looks for a loop][r-loop] |
| Mounts | Enters them. An option [stays on one device][r-dev] |
| Results | fd sends [groups][f-batch] through a queue with a limit, so a slow reader slows the walk. After [100 ms][f-100] it shows what it has |
| Names | fd [escapes][f-esc] control, bidi and invisible characters on a terminal. Of all that we read, only fd does this |

## Where the projects disagree

1. **Overflow.** The [manual of inotify][inotify] says that events are lost and that a
   program must repair its data. No project does it. All of them can show an old list
   until the user loads it again.
2. **Many new files.** KDE lists the full folder again. GLib asks for each file. KDE is
   better for 10,000 new files. GLib is better for one new file in a folder of 40,000.
3. **A file that grows.** KDE shows the new size two times each second. GNOME waits
   until the program closes the file.
4. **Names that are not UTF-8.** GLib keeps the bytes. KDE loses them.
5. **Folders that show two times.** Only GNOME remembers each folder.

## Security: what went wrong before

| Case | What happened | What follows for us |
|---|---|---|
| [CVE-2019-14744][c1], KDE | A `.desktop` or `.directory` file could contain a shell command. The search for its icon ran it | Never read a file to list it |
| [CVE-2017-14604][c2], GNOME Files | A `.desktop` file showed a false name that ended in ".pdf" | Show the real name of the file. Never the name that it claims |
| [CVE-2017-11421][c3], GNOME thumbnails | A file name was part of a script. A look at the folder ran it | No shell, and no name in a script. Previews are not part of this work |
| [CVE-2021-32563][c4], Thunar | A file on the command line opened its program without a question | An address that is a file must not run it |
| [CVE-2026-110236][c5], Dolphin | A folder name with a quote ran a command, if the user had set a command with `{path}` for a double click. KDE does not call it a security problem. Debian lists its trixie package as vulnerable | No shell |
| [CVE-2026-131961][c6], Ark | A program read a name in an archive as an option | Put `--` before each name. `ripgrep.cpp` does this |
| [CVE-2026-41525][c7], Dolphin | A program in a sandbox could make Dolphin open a script | As for Thunar |
| [CVE-2009-3376][c8], Firefox, and [T1036.002][c9] | U+202E turns text around, so "exe" can look like "pdf". We found no report for a Linux file manager | Make these characters visible |

We found no public report about rich text in the tooltip of a file manager. We tested
it on Qt, and it works (see the next section).

## Problems in our code, now repaired

The research found these in our own code. The Explorer has a repair and a test for
each one. The checks are in `src/kde/guard.h`, most tests are in
`tests/test-hostile.cpp`, and the rules are in `spec.md`. The table shows the code
as it was, so the line numbers are old. The order is by importance.

Two small parts stay open:

- `.hidden` can still become a pipe between our check and the moment that KDE reads it.
- The dialogs of KDE itself, such as Properties, show a name in the way of KDE.

| # | Problem | Where | Known by |
|---|---|---|---|
| 1 | **A folder can stop the Explorer.** If `.hidden` is a FIFO, KDE opens it on the main thread and waits for ever. | `src/kde/jobs.cpp:109` starts it. The cause is in [KDE][k-hid] | Tested on the class of KDE that we use |
| 2 | **A long line can stop the Explorer.** For each match, the code decodes the line again from its start. A line of 160 KB with 80,000 matches took 6 s. We accept files of 10 MB, and a minified script is one line | `src/kde/ripgrep.cpp:111-113` | Tested on a copy of the loop |
| 3 | **A tooltip reads a name as HTML.** A name such as `<b>bill</b>.pdf` shows as "bill.pdf", and a name can make the tooltip read other files | `src/ui/filelist.cpp:243`, `:249` | Tested on `QToolTip` |
| 4 | **An error message has the same problem.** The path is part of the text of a `QMessageBox`, which finds HTML by itself | `src/ui/mainwindow.cpp:472`, text from `src/ui/folderview.cpp:386` | Reading |
| 5 | **Two files can have one address.** The names `a\xFF` and `a\xFE` both become `a\uFFFD`. If a file with that exact name exists too, Delete or Open on one of them acts on it | `src/kde/kdefiles.cpp`, `infoOf()`. The cause is in Qt and KDE | The address is tested. Delete is by reading |
| 6 | **A double click can stop the Explorer.** We open each `x.desktop` on the main thread to look for a place. If it is a FIFO, the open waits for ever | `src/kde/links.cpp:25`, from `kdefiles.cpp:163` | Tested on `KDesktopFile` |
| 7 | **Bidi characters show as they are.** `photo` + U+202E + `gpj.sh` looks like `photohs.jpg`. The Type column tells the truth, but Large icons has no such column | All names: `filelist.cpp`, `results.cpp`, `navpane.cpp`, `titlebar.cpp`, `addressbar.cpp`, `crumbmenu.cpp`, `draglabel.cpp` | Reading |
| 8 | **A search enters a network disk that is a folder here.** `isRemote()` knows only addresses, and `canSearchText()` looks only at the first folder. A search from `/` thus reads all of a mounted share, with 4 lists at a time | `src/kde/paths.cpp:133-145` | Reading |
| 9 | **The name search has no limit for folders.** It stops at 10,000 matches, but not at any number of folders. A hostile disk can fill the memory with the queue | `src/ui/search.cpp:117` | Reading |
| 10 | **The search shows files that the folder hides.** The folder obeys `.hidden`, but `KIO::listDir` does not | `src/ui/search.cpp:111` | Tested |
| 11 | A line break in a name can put a cell on two lines, and `&` in a folder name becomes a shortcut mark in the history menu | `filelist.cpp:102`, `addressrow.cpp:147` | Reading |

What was good before: no shell runs, a double click on a script does not run it
([KDE turns this off][k-exec] and we do not turn it on), the list never reads the
contents of a `.desktop` file, and a search never enters a link.

## What we take, and where we differ

| Subject | We take | We differ |
|---|---|---|
| Walk | Threads that take work from each other, depth first, from ripgrep | At most 4 threads. More threads gave us little |
| Results | Groups and a queue with a limit, from fd | We stop at a limit of matches |
| Links | Never enter them, as KDE, GNOME, Thunar and ripgrep do | The kernel must refuse a link too, so that a change during the walk does not help an attacker |
| Folders that show two times | The memory of GNOME: device and inode | - |
| Mounts | "Local only", from GNOME | We decide from the mount table before we open the folder. A dead server blocks the open itself |
| Type and icon | From the name, as KDE | Never from the contents during a search |
| Names on the screen | The escape list of fd | We show a visible mark, because we are not a terminal |
| `.hidden` | - | We do not read it in step 1 |

## Requirements

"The reader" is the new code. The numbers T1, T2, ... are the threats of the next
table. If we accept this design, the requirements go into a requirements file and get
their permanent ids there.

1. The reader shall only read. It shall not contain a function that writes, creates,
   renames or deletes.
2. The reader shall open folders only. It shall not open a file, for any reason.
3. The reader shall open the start folder one time. It shall open each other folder
   with `openat2`, relative to the start folder.
4. The reader shall use `O_DIRECTORY`, `O_NOFOLLOW`, `O_NONBLOCK` and `O_CLOEXEC`, and
   `RESOLVE_BENEATH`, `RESOLVE_NO_SYMLINKS` and `RESOLVE_NO_MAGICLINKS`.
5. If the kernel does not have `openat2`, the search shall use KDE, as it does now.
6. The reader shall not enter a folder whose device and inode it entered before.
7. The reader shall read the mount table before it starts. It shall not enter a mount
   that is a network, FUSE, automount or system file system.
8. If the start folder is on such a mount, the search shall use KDE.
9. The reader shall stop at 10,000 matches, 2,000,000 names, 200,000 waiting folders
   or a path of 4,095 bytes. The search shall then say that it is not complete.
10. The reader shall not run on the main thread. `cancel()` shall return at once and
    shall not wait for a thread.
11. If a folder gives an error, the reader shall continue with the next folder. Only an
    error of the start folder goes to the user.
12. If a name is not valid UTF-8, the user shall see the file. No command shall act on
    it.
13. The interface shall show each name as plain text.
14. The interface shall show a visible mark for each control, bidi and invisible
    character.

`openat2` replaces a chain of `openat` calls with `O_NOFOLLOW`. The chain needs an open
folder for each level. `openat2` needs one, and it refuses a link in each part of the
path. We measured one thread over 81,930 names: 113 to 125 ms with `openat2`, and 109 to
183 ms with `openat`. The difference is noise.

`RESOLVE_BENEATH` permits a mount. Requirement 7 must thus stop at mounts itself.

## Threats

| # | Threat | What we do | Test |
|---|---|---|---|
| T1 | A link goes out of the folder, or makes a loop | 3, 4 | Links to `/`, to `..` and to themselves. The search gives only the links |
| T2 | A folder becomes a link during the walk | 4 | A thread changes a folder into a link and back. No name from outside comes |
| T3 | A mount shows the same tree again | 6 | A bind mount of a parent, in a container. Each folder shows one time |
| T4 | A dead server blocks the walk | 7, 10 | A FUSE folder that never answers. The search ends and the window reacts |
| T5 | A FIFO, a device or a socket | 2 | One of each, also as `.hidden`, `.directory` and `x.desktop`. The search ends in 1 s |
| T6 | A disk with too many files, or too deep | 9 | Low limits in the test, 5,000 levels. The search ends and says that it is not complete |
| T7 | HTML in a name | 13 | The name with `<img>`. The tooltip and the message show each character |
| T8 | Bidi, control and invisible characters, line breaks | 14 | One name for each class. The text on the screen has the mark |
| T9 | Bytes that are not UTF-8 | 12 | `a\xFF`, `a\xFE` and `a\uFFFD` in one folder. Delete on the first deletes nothing |
| T10 | A name that looks like an option or a command | No program gets a name from the reader | The names `-rf`, `$(id)` and `` `id` `` are only results |
| T11 | A `.desktop` file with a false name or icon | 2. The name comes from the disk | `Name=bill.pdf`. The result shows the name of the file |
| T12 | The disk goes away, or files go during the walk | 11 | A thread deletes files during the walk. The search ends without a message |
| T13 | `/proc` and `/sys` | 7 | A search from `/` gives no name from them |
| T14 | An error in our parser of folder data | `readdir` of the C library reads it, not we | The tests run with the sanitizers |

T5, T7, T8 and T9 are problems of the interface or of KDE now, not only of the new code.

## The differential test

The user must not see which code made a list. One test makes one folder with all odd
cases. It then lists the folder with KDE and with our reader, and compares.

- The odd cases: a file, a folder, an empty file, a sparse file of 3 GB, a link to a
  file, a link to a folder, a broken link, a link to itself, a FIFO, a socket, a file
  without permissions, a folder without permissions, dates before 1970 and after 2038,
  a name of 255 bytes, a name with a line break, names in two Unicode forms, dot files,
  an entry in `.hidden`, and bytes that are not UTF-8.
- The test sorts both lists by the bytes of the name.
- It compares each field of `FileInfo`: `url`, `name`, `label`, `folder`, `hidden`,
  `link`, `target`, `size`, `modified`, `created` and `accessed`.
- It then calls `describe()` on both and compares `type`, `icon` (its name),
  `attributes`, `owner` and `linkTo`.
- For `own` it compares the `KFileItem` with `cmp()`, because the menus use it.
- A new field in `FileInfo` must make the test fail until somebody adds it. The test
  uses a structured binding, so that a new field does not compile.
- A second test makes 200 random trees from a fixed seed. It compares the results of
  the search now with the results of the new search.

The comparison has two exceptions. The list of the test names them: a file with a bad
name (requirement 12), and a mount that we do not enter (requirement 7).

## Step 1: the name search

### The interface

`Search` walks the folders itself now, with one task for each folder. That moves behind
`Files`, next to `searchText`. Windows can then use its own functions.

```cpp
struct NameQuery {
    QUrl folder;
    QString text;        // words, or a pattern with * and ?
    bool hidden = false; // also hidden files, and also in hidden folders
    int matches = 10000;
};
// Finds names in the folder and below it. found() comes in groups, in no order.
// It never enters a link.
virtual Task *searchNames(const NameQuery &query, QObject *owner) = 0;
```

Two more changes:

- `Search::matches()` moves to `src/files/`, as `NameMatcher`. It prepares the pattern
  one time, not for each name. Each implementation uses the same rules.
- `Task` gets a way to say "not complete", for the limits. `Search::isFull()` shows it.

The rule about bad names needs one new field in `FileInfo`: `bool usable = true`. The
interface turns off all commands for a file that is not usable.

### The parts

| Part | Where | What it does |
|---|---|---|
| `NameMatcher` | `src/files/` | Text in, yes or no out. Knows no files |
| `LocalWalk` | `src/kde/localwalk.cpp` | The threads and the system calls. Uses no KDE and no widgets, so a test can use it alone |
| `LocalNameSearch` | `src/kde/` | A `Task`. Takes the groups on the main thread and makes each `FileInfo` |
| `KioNameSearch` | `src/kde/` | A `Task`. The loop of today, for network places and as the second way |

### How it works

1. The main thread asks for the search. A thread reads the mount table and opens the
   start folder.
2. Up to 4 threads walk. Each reads one folder with `readdir`. The kind of an entry
   comes from `d_type`. If the file system does not say, `statx` without links says it.
3. A name that matches gets one `statx`, and a second one if it is a link, as KDE does.
4. The thread puts these values into the same record that KDE uses (`UDSEntry`).
5. Groups go to the main thread each 100 ms, or at 200 matches. The first group goes at
   once.
6. The main thread makes the `KFileItem` and calls `infoOf()`, the same function as now.
   The fields are thus equal, and the menus continue to work.

`cancel()` sets a flag and leaves. The threads own their data together, so the task can
go before they end. All searches use one pool of 4 threads. A thread that a disk blocks
stays in the pool, so new searches cannot add threads without a limit. If the pool does
not start the work in 2 s, the search uses KDE.

### What we expect

A walk of 124,694 names took 74, 39 and 21 ms with 1, 2 and 4 threads and a warm cache.
The search of a whole disk now takes 1.7 s. 250 ms of that is the wait while the user
types. The target is 0.5 s with that wait. The first start with a cold disk is slower,
and we must measure it.

### The order of the work

1. Repair the problems of our code. Done.
2. `NameMatcher` and `searchNames` with `KioNameSearch` only. No change for the user.
3. The differential test and the tree of odd cases.
4. `LocalWalk`, with the tests T1 to T14, then `LocalNameSearch`.
5. Measure. If the search is not two times as fast, we do not keep it.

## Step 2: the list of a folder, later

The condition was: changes stay with the watch of KDE, and the slow list must not be
necessary for it. The source gives this answer:

- `KCoreDirLister` cannot do it. It compares each change with its own list, so it always
  makes the slow list. After each new file it makes that list again.
- `KDirWatch` can do it. It is a public class of KDE Frameworks. It only says "this
  folder changed" or "this file changed", and needs no list.

Step 2 is thus possible without our own inotify code: our reader makes the list, and
`KDirWatch` says when to read again. The comparison of the old and the new list becomes
our work. `KDirWatch` also has these limits, and we would keep them:

- It loses events when the queue overflows, and it does not tell us. We would compare the
  time of the folder when the window becomes active.
- It does not tell about an unmount. The design of This PC already gets that from Solid.
- It looks each 5 s on NFS, and sees no remote changes on SMB and FUSE. We would use KDE
  for these mounts, as now.

Step 2 also repairs problem 1 at its cause, because `KCoreDirLister` goes away for local
folders. We decide on step 2 when step 1 is in use, the differential test is green, and a
measurement shows that the list of KDE is still the slow part.

Rules for step 2, from the comparison above: start the watch before the list. Join
events for 200 ms. Update a file that grows at most two times each second. If more than
100 files change together, list the folder again.

## The change to the winlike rule

This is a proposal. We change the rule when the code of step 1 comes.

```diff
--- a/.claude/rules/winlike.md
+++ b/.claude/rules/winlike.md
@@ The Explorer keeps file access apart from the interface
-| `explorer/src/kde/` | The implementation for Linux | KIO, all KDE Frameworks, Linux paths |
+| `explorer/src/kde/` | The implementation for Linux | KIO, all KDE Frameworks, Linux paths, and system calls that only read folders |
@@
+## Our own reader of local folders
+
+`src/kde/localwalk.cpp` is the only file that reads folders without KIO. The
+reasons are in `utils/winlike/docs/local-files.md`.
+
+- It only reads. It never opens a file, never enters a link and never starts a
+  program.
+- It never runs on the main thread.
+- Each `FileInfo` from it is equal to the one from KIO. The differential test
+  compares each field. Never add an exception to that test to make a change pass.
+- Network places and all changes to files stay with KIO.
+
+## Names of files are hostile
+
+- Show a name as plain text. Give no name to a widget that can read HTML
+  (`QToolTip`, `QLabel`, `QMessageBox`) without an escape or `Qt::PlainText`.
+- Never put a name in a shell command. Put `--` before a name in the arguments
+  of a program.
+- Never open a file to list it. A FIFO blocks the open for ever.
```

## The sources

| Project | Version | Commit |
|---|---|---|
| KIO | 6.13.0, as in Debian 13 | `c8c28fa3abd0` |
| KCoreAddons | 6.13.0, as in Debian 13 | `165a0df1da5c` |
| Dolphin | branch 25.04, October 2026 | `732a64195e23` |
| GNOME Files | main, December 2026 | `f2185349f97b` |
| GLib | main, December 2026 | `3bf410cbd857` |
| Thunar | main, December 2026 | `7bad217747c3` |
| libfm-qt | main, December 2026 | `801e8fd77c51` |
| ripgrep | main, December 2026 | `496a9db8afad` |
| fd | main, December 2026 | `5affead91416` |

[k-mask]: https://github.com/KDE/kcoreaddons/blob/165a0df1da5c1b5e34ab355232b1d9e4d575c6a4/src/lib/io/kdirwatch.cpp#L683
[k-over]: https://github.com/KDE/kcoreaddons/blob/165a0df1da5c1b5e34ab355232b1d9e4d575c6a4/src/lib/io/kdirwatch.cpp#L425-L428
[k-limit]: https://github.com/KDE/kcoreaddons/blob/165a0df1da5c1b5e34ab355232b1d9e4d575c6a4/src/lib/io/kdirwatch.cpp#L693-L700
[k-stat]: https://github.com/KDE/kcoreaddons/blob/165a0df1da5c1b5e34ab355232b1d9e4d575c6a4/src/lib/io/kdirwatch.cpp#L728-L750
[k-nfs]: https://github.com/KDE/kcoreaddons/blob/165a0df1da5c1b5e34ab355232b1d9e4d575c6a4/src/lib/io/kdirwatch.cpp#L184-L189
[k-200]: https://github.com/KDE/kio/blob/c8c28fa3abd0d3dd8bdc3c7424830e301367b96d/src/core/kcoredirlister.cpp#L1080-L1105
[k-new]: https://github.com/KDE/kio/blob/c8c28fa3abd0d3dd8bdc3c7424830e301367b96d/src/core/kcoredirlister.cpp#L1061-L1086
[k-first]: https://github.com/KDE/kio/blob/c8c28fa3abd0d3dd8bdc3c7424830e301367b96d/src/core/kcoredirlister.cpp#L190-L196
[k-lstat]: https://github.com/KDE/kio/blob/c8c28fa3abd0d3dd8bdc3c7424830e301367b96d/src/kioworkers/file/file_unix.cpp#L253-L282
[k-rec]: https://github.com/KDE/kio/blob/c8c28fa3abd0d3dd8bdc3c7424830e301367b96d/src/core/listjob.cpp#L114
[k-hid]: https://github.com/KDE/kio/blob/c8c28fa3abd0d3dd8bdc3c7424830e301367b96d/src/core/kcoredirlister.cpp#L2765-L2798
[k-exec]: https://github.com/KDE/kio/blob/c8c28fa3abd0d3dd8bdc3c7424830e301367b96d/src/gui/openurljob.h#L88-L93
[d-200]: https://github.com/KDE/dolphin/blob/732a64195e23233581f5496cda2f7810fc746930/src/kitemviews/kfileitemmodelrolesupdater.cpp#L49-L57
[d-plain]: https://github.com/KDE/dolphin/blob/732a64195e23233581f5496cda2f7810fc746930/src/views/tooltips/dolphinfilemetadatawidget.cpp#L36
[g-mask]: https://github.com/GNOME/glib/blob/3bf410cbd8575c6f6d166c21e06151f4712d45dd/gio/inotify/inotify-path.c#L40
[g-over]: https://github.com/GNOME/glib/blob/3bf410cbd8575c6f6d166c21e06151f4712d45dd/gio/inotify/inotify-path.c#L558-L564
[g-miss]: https://github.com/GNOME/glib/blob/3bf410cbd8575c6f6d166c21e06151f4712d45dd/gio/inotify/inotify-missing.c#L32
[g-800]: https://github.com/GNOME/glib/blob/3bf410cbd8575c6f6d166c21e06151f4712d45dd/gio/glocalfilemonitor.c#L35-L36
[g-10]: https://github.com/GNOME/glib/blob/3bf410cbd8575c6f6d166c21e06151f4712d45dd/gio/inotify/inotify-kernel.c#L56-L57
[g-inv]: https://github.com/GNOME/glib/blob/3bf410cbd8575c6f6d166c21e06151f4712d45dd/gio/glocalfileinfo.c#L1784-L1790
[g-hid]: https://github.com/GNOME/glib/blob/3bf410cbd8575c6f6d166c21e06151f4712d45dd/gio/glocalfileinfo.c#L1673-L1705
[n-fail]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-monitor.c#L180
[n-mount]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-monitor.c#L46-L64
[n-chg]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-monitor.c#L75-L79
[n-int]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-files-view.c#L72-L80
[n-first]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-directory-async.c#L687-L696
[n-100]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-directory-async.c#L28-L31
[n-nof]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-file-utilities.c#L1223-L1228
[n-seen]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-file-utilities.c#L1249-L1265
[n-local]: https://github.com/GNOME/nautilus/blob/f2185349f97beee15ef6803c9b85503cadec222a/src/nautilus-file-utilities.c#L1245-L1247
[t-unm]: https://github.com/xfce-mirror/thunar/blob/7bad217747c3b15f7ac928bfd6012a8544648b64/thunar/thunar-folder.c#L1100-L1106
[t-25]: https://github.com/xfce-mirror/thunar/blob/7bad217747c3b15f7ac928bfd6012a8544648b64/thunar/thunar-folder.c#L32
[t-first]: https://github.com/xfce-mirror/thunar/blob/7bad217747c3b15f7ac928bfd6012a8544648b64/thunar/thunar-folder.c#L1318-L1325
[t-nof]: https://github.com/xfce-mirror/thunar/blob/7bad217747c3b15f7ac928bfd6012a8544648b64/thunar/thunar-io-jobs.c#L1656-L1662
[l-unm]: https://github.com/lxqt/libfm-qt/blob/801e8fd77c512e2c10435e01b23ee13d5eeca359/src/core/folder.cpp#L453-L457
[l-pend]: https://github.com/lxqt/libfm-qt/blob/801e8fd77c512e2c10435e01b23ee13d5eeca359/src/core/folder.cpp#L241-L243
[l-first]: https://github.com/lxqt/libfm-qt/blob/801e8fd77c512e2c10435e01b23ee13d5eeca359/src/core/folder.cpp#L762-L789
[r-12]: https://github.com/BurntSushi/ripgrep/blob/496a9db8afade4e21334133af92fabff15f7cf4e/crates/ignore/src/walk.rs#L1581-L1587
[r-steal]: https://github.com/BurntSushi/ripgrep/blob/496a9db8afade4e21334133af92fabff15f7cf4e/crates/ignore/src/walk.rs#L1702-L1750
[r-loop]: https://github.com/BurntSushi/ripgrep/blob/496a9db8afade4e21334133af92fabff15f7cf4e/crates/ignore/src/walk.rs#L2087-L2116
[r-dev]: https://github.com/BurntSushi/ripgrep/blob/496a9db8afade4e21334133af92fabff15f7cf4e/crates/ignore/src/walk.rs#L1835-L1849
[f-batch]: https://github.com/sharkdp/fd/blob/5affead914165b146cfc7d2e0a8a571906e6c892/src/walk.rs#L72-L120
[f-100]: https://github.com/sharkdp/fd/blob/5affead914165b146cfc7d2e0a8a571906e6c892/src/walk.rs#L122-L125
[f-esc]: https://github.com/sharkdp/fd/blob/5affead914165b146cfc7d2e0a8a571906e6c892/src/sanitize.rs#L6-L25
[inotify]: https://man7.org/linux/man-pages/man7/inotify.7.html
[c1]: https://kde.org/info/security/advisory-20190807-1.txt
[c2]: https://security-tracker.debian.org/tracker/CVE-2017-14604
[c3]: https://nvd.nist.gov/vuln/detail/CVE-2017-11421
[c4]: https://nvd.nist.gov/vuln/detail/CVE-2021-32563
[c5]: https://security-tracker.debian.org/tracker/CVE-2026-110236
[c6]: https://security-tracker.debian.org/tracker/CVE-2026-131961
[c7]: https://security-tracker.debian.org/tracker/CVE-2026-41525
[c8]: https://nvd.nist.gov/vuln/detail/CVE-2009-3376
[c9]: https://attack.mitre.org/techniques/T1036/002/
