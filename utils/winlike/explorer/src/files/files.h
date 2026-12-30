// All that the Explorer needs from the system. Each system has one
// implementation: src/kde/ is the one for Linux.
//
// The user interface has no other way to a file, and knows no path rules. To
// it, a URL is only the name of a place. This interface makes each URL, and
// shows it to the user as a path.
//
// `owner` is the widget that asks. The task is its child (see task.h), and the
// dialogs of the system open above its window.
#pragma once
#include "drop.h"
#include "fileinfo.h"
#include "location.h"
#include "nameconflict.h"
#include "task.h"
#include <QObject>
#include <QStringList>
#include <functional>
class QAction;
class QDropEvent;
class QPixmap;
class QPoint;
class QWidget;

// One open folder, always up to date. It ends when it is deleted.
class Watch : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;
    virtual void reload() = 0;
    virtual FileInfo folder() const = 0; // the folder itself. Null before the first files

Q_SIGNALS:
    void reset(); // forget all files
    void added(const QList<FileInfo> &files); // hidden files too
    void changed(const QList<std::pair<QUrl, FileInfo>> &files); // the URL before, and the file now. A new name comes here
    void removed(const QList<QUrl> &urls);
    void done();
    void failed(const QString &error);
};

// The folders that continue a text in the address bar.
class Suggestions : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;
    virtual void setFolder(const QUrl &folder) = 0; // for a text that is not a full path. Can be empty
    virtual QStringList find(const QString &text) = 0; // what is known now

Q_SIGNALS:
    void more(); // a slow place answered: find() gives more
};

struct TextQuery {
    QUrl folder;
    QString text; // not a pattern. An upper-case letter makes the case count
    bool hidden = false;
    int lines = 2000, linesPerFile = 100, width = 300;
    qint64 fileSize = 10 * 1024 * 1024;
};

class Files : public QObject
{
    Q_OBJECT
public:
    using QObject::QObject;

    // Places and paths.
    // The contents of This PC that are known now, each with its section, its type
    // and its icon. No icon: a folder. It never waits for a disk.
    virtual QList<FileInfo> computer() const = 0;
    virtual void refreshComputer() {} // asks the disks for their space again. placesChanged() tells the answer
    QList<Crumb> places() const; // those of them that the user can open now
    virtual QList<QUrl> defaultPins() const = 0; // Quick access, before the user changes it
    QList<Crumb> crumbs(const QUrl &url) const; // from This PC or Network, down to the place. Never empty
    QString toText(const QUrl &url) const; // the path, as the user writes it
    // The same, only to read. It never has the user name of a server, and it has
    // the marks of Location::shownName().
    virtual QString shownPath(const QUrl &url) const = 0;
    // Accepts all that toText() gives, and a path relative to `current`. Gives
    // an invalid URL if it does not understand.
    QUrl fromText(const QString &text, const QUrl &current) const;
    virtual QUrl parentOf(const QUrl &url) const = 0; // the folder on the disk. crumbs() can go another way
    virtual QString nameError(const QString &name) const = 0; // why a file cannot have this name. Empty: it can
    // Why no command can use this file, for the user. Empty: it can. Each
    // function below that opens or changes a file obeys this without a question.
    virtual QString problemOf(const QUrl &) const { return {}; }
    virtual Suggestions *suggestions(QObject *owner) = 0;

    // Read.
    virtual Task *look(const QUrl &url, QWidget *owner) = 0; // found() has one file: this one
    virtual Task *list(const QUrl &folder, bool hidden, QObject *owner) = 0; // one time. No questions to the user
    virtual Watch *watch(const QUrl &folder, QWidget *owner) = 0;
    // Fills the attributes, the owner, the place of a link, and the type and the icon
    // that the name gives. It never waits for a disk. False: only the file itself has the
    // correct type and icon, because its name does not say, or because it is a link.
    // The icon is a plain one then, and readDetails() has the correct one.
    virtual bool describe(FileInfo &file) const = 0;
    // For files after describe(). found() has them with the correct type and icon, in parts.
    virtual Task *readDetails(const QList<FileInfo> &files, QObject *owner) const = 0;
    // The type that the name gives, without a look at the disk, so it is fast for
    // 40,000 files. Empty if the name does not say.
    // Small pictures of what is in the files, at most `pixels` wide and high, in
    // this order. A program of its own reads the files, because a bad file can
    // stop it. picture() comes for each file that has one. Without `network`, no
    // file on the network has one, because the whole file must come over it.
    virtual Task *thumbnails(const QList<FileInfo> &files, int pixels, bool network, QObject *owner) = 0;
    virtual QString typeFromName(const FileInfo &file) const = 0;
    virtual bool isRemote(const QUrl &url) const = 0; // be easy on the network
    virtual bool canSearchIn(const FileInfo &folder) const = 0; // no: it holds no files of the user
    virtual bool canSearchText(const QUrl &folder) const = 0; // never waits for a disk
    virtual Task *searchText(const TextQuery &query, QObject *owner) = 0; // all lines of one file together

    // Open.
    // With its program. Only the URL is necessary. If the file is a link to a
    // place, found() has that place, and no program starts.
    virtual Task *open(const FileInfo &file, QWidget *owner) = 0;
    virtual Task *eject(const FileInfo &disk, QWidget *owner) = 0; // done() has the error
    virtual bool canOpenTerminal(const QUrl &folder) const = 0;
    virtual Task *openTerminal(const QUrl &folder, QWidget *owner) = 0;
    // The entries of other programs for a menu. The owner keeps them, so it
    // must live as long as the menu.
    virtual QList<QAction *> openWithEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner) = 0;
    virtual QList<QAction *> otherEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner) = 0;
    virtual void showProperties(const QList<FileInfo> &files, QWidget *owner) = 0;

    // Change. The system asks the questions, shows the progress and the errors
    // of rename, remove and paste, and keeps the steps for Undo.
    virtual Task *makeFolder(const QUrl &folder, const QString &name, QWidget *owner) = 0; // shows no error
    // What "New" can make, as known now. `label` is for the menu, `name` is the first
    // name of the new file, and `url` is the file to copy. No URL: an empty file.
    virtual QList<FileInfo> templates() const = 0;
    virtual void refreshTemplates() {} // looks again. templatesChanged() tells the answer
    virtual Task *makeFile(const QUrl &folder, const FileInfo &from, const QString &name, QWidget *owner) = 0; // shows no error
    virtual Task *rename(const FileInfo &file, const QString &name, QWidget *owner) = 0; // found() has the file with its new name
    // The same for many files, one after the other, and one step for Undo. It stops at
    // the first file that fails. found() then has the files before it, in this order.
    virtual Task *renameAll(const QList<FileInfo> &files, const QStringList &names, QWidget *owner) = 0;
    virtual Task *askRename(const QList<FileInfo> &files, QWidget *owner) = 0; // in a dialog of the system
    virtual Task *remove(const QList<FileInfo> &files, bool permanently, QWidget *owner) = 0;
    // The Recycle Bin. watch(Location::recycleBin()) gives its files, and remove()
    // deletes them for ever. The system asks before it empties the bin, and before
    // a file replaces a different one.
    virtual Task *restore(const QList<FileInfo> &files, QWidget *owner) = 0; // a folder that is gone comes back too
    virtual Task *emptyBin(QWidget *owner) = 0;
    virtual void putInClipboard(const QList<FileInfo> &files, bool cut) = 0;
    virtual bool clipboardHasFiles() const = 0;
    // Runs when a copy or a move finds a different file with the same name. The
    // answer can come later, and nothing changes before it. Without this function,
    // the system asks in its own window. Two folders with one name become one.
    std::function<void(const NameConflict &conflict, QWidget *window, std::function<void(ConflictAnswer)> answer)> onConflict;
    virtual Task *paste(const QUrl &folder, QWidget *owner) = 0;
    virtual bool canUndo() const = 0;
    virtual void undo() = 0;

    // Drags of files. dropAction() is the rule of Windows: a move on the same
    // drive and else a copy. Ctrl copies, Shift moves, and Alt or both make a
    // link. None: the drop does nothing, because the files are there already, or
    // because a folder cannot go into itself. It never waits for a disk.
    DropAction dropAction(const DraggedFiles &files, const QUrl &folder, Qt::KeyboardModifiers keys) const;
    virtual bool sameDrive(const QUrl &a, const QUrl &b) const = 0; // never waits for a disk
    // A copy into its own folder gets a free name, "notes - Copy.txt".
    virtual Task *transfer(const QList<QUrl> &files, const QUrl &folder, DropAction action, QWidget *owner) = 0;
    virtual void dragFiles(const DraggedFiles &files, const QPixmap &picture, const QPoint &hotSpot, QWidget *source) = 0; // as drag()
    virtual DraggedFiles draggedFiles(const QDropEvent &event) const = 0; // of each program. Empty: this drag holds none
    virtual const QObject *dataOf(const QDropEvent &event) const = 0; // lives as long as what the drag holds

    // Links, and drags of places. A place is a folder or one of location.h.
    // The system chooses the kind of link and a free name, "Downloads - Shortcut".
    virtual Task *makeLinks(const QList<QUrl> &places, const QUrl &folder, QWidget *owner) = 0;
    // Runs until the user drops the places or presses Esc. The source can be
    // deleted during that time.
    virtual void drag(const QList<QUrl> &places, const QPixmap &picture, const QPoint &hotSpot, QWidget *source) = 0;
    virtual QList<QUrl> draggedPlaces(const QDropEvent &event) const = 0; // empty: this drag holds none

    // The desktop.
    virtual void addShadow(QWidget *window) = 0; // for a window without a frame, after it shows

Q_SIGNALS:
    void placesChanged(); // places() gives something different, thus crumbs() too
    void clipboardChanged();
    void undoChanged();
    void templatesChanged();

protected:
    // The same, but never for the places of location.h or for an empty text.
    virtual QList<Crumb> pathCrumbs(const QUrl &url) const = 0;
    virtual QString pathText(const QUrl &url) const = 0;
    virtual QUrl parsePath(const QString &text, const QUrl &current) const = 0; // current is empty if there is no folder
};
