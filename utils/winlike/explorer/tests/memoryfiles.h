// Files in memory, with the paths of Windows: drive letters, "\", shares, and
// names that ignore the case. It proves that the user interface works without
// KDE, and that it knows no path rules of Linux.
#pragma once
#include "files.h"
#include <QMap>
#include <QPixmap>
#include <QPointer>
#include <functional>

class MemoryWatch;
class QMimeData;

class MemoryFiles : public Files
{
    Q_OBJECT
public:
    struct Node {
        QString path; // "C:\Users\Ann", with its real case
        bool folder = false, hidden = false;
        QString text;
        QDateTime modified;
        QUrl target; // of a link
    };
    MemoryFiles();
    // For the tests. A change goes to each open folder, as a real one does.
    static QUrl u(const QString &path);
    void put(const QString &path, const QString &text = {}, bool hidden = false); // and its folders
    void putFolder(const QString &path);
    void take(const QString &path);
    bool has(const QString &path) const { return m_nodes.contains(path.toLower()); }
    QStringList calls; // what the user interface asked for, "open C:\a.txt"
    int batch = 50, delay = 0; // the files in one part, and the time between two parts
    int running = 0;           // tasks that did not end
    int described = 0;
    // The calls that can read a disk before they return, and how long each one
    // then waits. A window that makes such a call stops for that time.
    int slowDisk = 0; // ms
    mutable QStringList diskCalls;
    bool textSearch = true;
    void setPlaces(const QList<Crumb> &places); // a drive came or went
    QString failNext; // the next task fails with this text
    static QMimeData *dragData(const QList<QUrl> &places);
    QPixmap dragPicture; // of the last drag
    QPoint dragHotSpot;

    QList<FileInfo> computer() const override;
    void refreshComputer() override { calls << QStringLiteral("refresh the disks"); }
    QHash<QUrl, std::pair<quint64, quint64>> space; // of a disk: all, and free
    QList<QUrl> defaultPins() const override;
    QString shownPath(const QUrl &url) const override { return Location::shownName(toText(url)); }
    QUrl parentOf(const QUrl &url) const override;
    QString nameError(const QString &name) const override;
    Suggestions *suggestions(QObject *owner) override;
    Task *look(const QUrl &url, QWidget *owner) override;
    Task *list(const QUrl &folder, bool hidden, QObject *owner) override;
    Watch *watch(const QUrl &folder, QWidget *owner) override;
    bool describe(FileInfo &file) const override; // false for the names in `contents`
    Task *readDetails(const QList<FileInfo> &files, QObject *owner) const override;
    QHash<QString, QString> contents; // the type that a file itself has, by its name
    int detailsDelay = 0; // ms, before readDetails() answers
    mutable QList<QStringList> read; // the names of each call
    QString typeFromName(const FileInfo &file) const override { return file.name.section(u'.', -1).toUpper() + QStringLiteral(" File"); }
    bool isRemote(const QUrl &url) const override;
    bool canSearchIn(const FileInfo &) const override { return true; }
    bool canSearchText(const QUrl &folder) const override { return textSearch && !isRemote(folder); }
    Task *searchText(const TextQuery &query, QObject *owner) override;
    Task *open(const FileInfo &file, QWidget *owner) override;
    Task *eject(const FileInfo &disk, QWidget *owner) override;
    bool canOpenTerminal(const QUrl &) const override { return true; }
    Task *openTerminal(const QUrl &folder, QWidget *owner) override;
    QList<QAction *> openWithEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner) override;
    QList<QAction *> otherEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner) override;
    void showProperties(const QList<FileInfo> &files, QWidget *owner) override;
    Task *makeFolder(const QUrl &folder, const QString &name, QWidget *owner) override;
    QList<FileInfo> templates() const override;
    Task *makeFile(const QUrl &folder, const FileInfo &from, const QString &name, QWidget *owner) override;
    Task *rename(const FileInfo &file, const QString &name, QWidget *owner) override;
    Task *renameAll(const QList<FileInfo> &files, const QStringList &names, QWidget *owner) override;
    Task *askRename(const QList<FileInfo> &files, QWidget *owner) override;
    Task *restore(const QList<FileInfo> &files, QWidget *owner) override;
    Task *emptyBin(QWidget *owner) override;
    Task *thumbnails(const QList<FileInfo> &files, int pixels, bool network, QObject *owner) override; // a red picture for each .png
    QList<QStringList> pictured; // the names of each call
    Task *remove(const QList<FileInfo> &files, bool permanently, QWidget *owner) override;
    void putInClipboard(const QList<FileInfo> &files, bool cut) override;
    bool clipboardHasFiles() const override { return !m_clipboard.isEmpty(); }
    Task *paste(const QUrl &folder, QWidget *owner) override;
    bool canUndo() const override { return !m_undo.isEmpty(); }
    void undo() override;
    Task *makeLinks(const QList<QUrl> &places, const QUrl &folder, QWidget *owner) override;
    void drag(const QList<QUrl> &places, const QPixmap &picture, const QPoint &hotSpot, QWidget *source) override;
    QList<QUrl> draggedPlaces(const QDropEvent &event) const override;
    bool sameDrive(const QUrl &a, const QUrl &b) const override { return pathOf(a).left(2).compare(pathOf(b).left(2), Qt::CaseInsensitive) == 0; }
    Task *transfer(const QList<QUrl> &files, const QUrl &folder, DropAction action, QWidget *owner) override;
    void dragFiles(const DraggedFiles &files, const QPixmap &picture, const QPoint &hotSpot, QWidget *source) override;
    DraggedFiles draggedFiles(const QDropEvent &event) const override;
    const QObject *dataOf(const QDropEvent &event) const override;
    static QMimeData *filesData(const QList<QUrl> &files, const QByteArray &more = {});
    DraggedFiles lastDrag;
    void addShadow(QWidget *) override { calls << QStringLiteral("shadow"); }

    QList<FileInfo> children(const QUrl &folder) const;
    static QString pathOf(const QUrl &url);
    QString parentPath(const QString &path) const;

protected:
    QList<Crumb> pathCrumbs(const QUrl &url) const override;
    QString pathText(const QUrl &url) const override { return pathOf(url); }
    QUrl parsePath(const QString &text, const QUrl &current) const override;

private:
    void disk(const char *call) const;
    // `step` runs again after `delay` until it gives true. The task ends then.
    Task *start(QObject *owner, bool read, std::function<bool(Task *)> step);
    Task *change(QObject *owner, std::function<QList<FileInfo>()> work);
    FileInfo info(const Node &n) const;
    void move(const QString &from, const QString &to);
    void told(std::function<void(MemoryWatch *)> tell);
    QList<Crumb> m_places;
    QHash<QUrl, std::pair<QUrl, QDateTime>> m_deleted; // files in the bin: the place before, and when
    QMap<QString, Node> m_nodes; // by the path in small letters
    QStringList m_clipboard;
    bool m_cut = false;
    QList<std::function<void()>> m_undo;
    QList<QPointer<MemoryWatch>> m_watches;
};
