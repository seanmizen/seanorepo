// Files for Linux. KIO reads and changes the files, so local folders and
// network folders have the same code. Undo is one list for all programs.
#pragma once
#include "files.h"
#include <QPointer>
#include <QSet>
class KFileItem;
class Disks;
class Thumbnails;
class Places;
class QMimeData;

class KdeFiles : public Files
{
    Q_OBJECT
public:
    explicit KdeFiles(QObject *parent = nullptr);

    QList<FileInfo> computer() const override;
    void refreshComputer() override;
    QList<QUrl> defaultPins() const override;
    QString shownPath(const QUrl &url) const override;
    QUrl parentOf(const QUrl &url) const override;
    QString nameError(const QString &name) const override;
    QString problemOf(const QUrl &url) const override;
    Suggestions *suggestions(QObject *owner) override;

    Task *look(const QUrl &url, QWidget *owner) override;
    Task *list(const QUrl &folder, bool hidden, QObject *owner) override;
    Watch *watch(const QUrl &folder, QWidget *owner) override;
    void describe(FileInfo &file) const override;
    Task *thumbnails(const QList<FileInfo> &files, int pixels, bool network, QObject *owner) override;
    QString typeFromName(const FileInfo &file) const override;
    bool isRemote(const QUrl &url) const override;
    bool canSearchIn(const FileInfo &folder) const override;
    bool canSearchText(const QUrl &folder) const override;
    Task *searchText(const TextQuery &query, QObject *owner) override;

    Task *open(const FileInfo &file, QWidget *owner) override;
    Task *eject(const FileInfo &disk, QWidget *owner) override;
    bool canOpenTerminal(const QUrl &folder) const override;
    Task *openTerminal(const QUrl &folder, QWidget *owner) override;
    QList<QAction *> openWithEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner) override;
    QList<QAction *> otherEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner) override;
    void showProperties(const QList<FileInfo> &files, QWidget *owner) override;

    Task *makeFolder(const QUrl &folder, const QString &name, QWidget *owner) override;
    QList<FileInfo> templates() const override;
    void refreshTemplates() override;
    Task *makeFile(const QUrl &folder, const FileInfo &from, const QString &name, QWidget *owner) override;
    bool binOnDesktop() const override { return m_binOnDesktop; }
    void lookForBinOnDesktop() override;
    Task *putBinOnDesktop(bool on, QWidget *owner) override;
    Task *rename(const FileInfo &file, const QString &name, QWidget *owner) override;
    Task *renameAll(const QList<FileInfo> &files, const QStringList &names, QWidget *owner) override;
    Task *askRename(const QList<FileInfo> &files, QWidget *owner) override;
    Task *remove(const QList<FileInfo> &files, bool permanently, QWidget *owner) override;
    Task *restore(const QList<FileInfo> &files, QWidget *owner) override;
    Task *emptyBin(QWidget *owner) override;
    void putInClipboard(const QList<FileInfo> &files, bool cut) override;
    bool clipboardHasFiles() const override;
    Task *paste(const QUrl &folder, QWidget *owner) override;
    bool canUndo() const override;
    void undo() override;

    Task *makeLinks(const QList<QUrl> &places, const QUrl &folder, QWidget *owner) override;
    void drag(const QList<QUrl> &places, const QPixmap &picture, const QPoint &hotSpot, QWidget *source) override;
    QList<QUrl> draggedPlaces(const QDropEvent &event) const override;
    bool sameDrive(const QUrl &a, const QUrl &b) const override;
    Task *transfer(const QList<QUrl> &files, const QUrl &folder, DropAction action, QWidget *owner) override;
    void dragFiles(const DraggedFiles &files, const QPixmap &picture, const QPoint &hotSpot, QWidget *source) override;
    DraggedFiles draggedFiles(const QDropEvent &event) const override;
    static QMimeData *filesData(const DraggedFiles &files); // what dragFiles() gives to each program
    static QMimeData *dragData(const QList<QUrl> &places); // what drag() gives to each program

    void addShadow(QWidget *window) override;

protected:
    QList<Crumb> pathCrumbs(const QUrl &url) const override;
    QString pathText(const QUrl &url) const override;
    QUrl parsePath(const QString &text, const QUrl &current) const override;

private:
    // KDE makes one undo step for each job. Undo goes on after each step whose
    // number is here, down to the first step of the same work.
    QSet<quint64> m_joined;
    bool m_undoing = false; // a step that is here runs now
    QList<FileInfo> m_templates; // of the user
    QPointer<Task> m_templatesTask;
    bool m_binOnDesktop = false;
    Places *m_places;
    Disks *m_disks;
    Thumbnails *m_thumbnails;
};

// The file of KDE, and our plain data. The data keeps the file of KDE, which
// knows the MIME type and the answers of the network.
FileInfo infoOf(const KFileItem &item);
KFileItem itemOf(const FileInfo &file);
void tell(const QString &why, QWidget *window); // a message. It does not wait for the user
QUrl childOf(const QUrl &folder, const QString &name);
