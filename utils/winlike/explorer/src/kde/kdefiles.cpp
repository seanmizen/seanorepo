#include "kdefiles.h"
#include "jobs.h"
#include "links.h"
#include <KFileItem>
#include <KFileItemActions>
#include <KFileItemListProperties>
#include <KIO/CopyJob>
#include <KIO/DeleteOrTrashJob>
#include <KIO/FileUndoManager>
#include <KIO/Global>
#include <KIO/JobUiDelegateFactory>
#include <KIO/ListJob>
#include <KIO/MkdirJob>
#include <KIO/OpenUrlJob>
#include <KIO/Paste>
#include <KIO/PasteJob>
#include <KIO/StatJob>
#include <KJobUiDelegate>
#include <KJobWidgets>
#include <KPropertiesDialog>
#include <KTerminalLauncherJob>
#include <KUrlMimeData>
#include <QApplication>
#include <QClipboard>
#include <QMenu>
#include <QMimeData>

FileInfo infoOf(const KFileItem &item)
{
    FileInfo f;
    f.url = item.url();
    f.name = item.name();
    f.label = item.text();
    f.folder = item.isDir();
    f.hidden = item.isHidden();
    f.link = item.isLink();
    f.target = item.targetUrl();
    f.size = item.size();
    f.modified = item.time(KFileItem::ModificationTime);
    f.created = item.time(KFileItem::CreationTime);
    f.accessed = item.time(KFileItem::AccessTime);
    f.own = QVariant::fromValue(item);
    return f;
}
KFileItem itemOf(const FileInfo &file)
{
    return file.own.isValid() ? file.own.value<KFileItem>() : KFileItem(file.url);
}
static KFileItemList itemsOf(const QList<FileInfo> &files)
{
    KFileItemList out;
    for (const FileInfo &f : files)
        out.append(itemOf(f));
    return out;
}

// A job can fail during start(), which is before the owner has the task.
static void startSoon(KJob *job)
{
    QMetaObject::invokeMethod(job, [job] {
        if (job->error() != KJob::KilledJobError)
            job->start();
    }, Qt::QueuedConnection);
}

KdeFiles::KdeFiles(QObject *parent)
    : Files(parent)
{
    connect(QApplication::clipboard(), &QClipboard::dataChanged, this, &Files::clipboardChanged);
    connect(KIO::FileUndoManager::self(), &KIO::FileUndoManager::undoAvailable, this, &Files::undoChanged);
}
Suggestions *KdeFiles::suggestions(QObject *owner) { return new KdeSuggestions(owner); }

Task *KdeFiles::look(const QUrl &url, QWidget *owner)
{
    auto *job = KIO::stat(url, KIO::StatJob::SourceSide, KIO::StatDefaultDetails, KIO::HideProgressInfo);
    KJobWidgets::setWindow(job, owner->window());
    return new JobTask(job, JobTask::Read, owner, [job, url] {
        FileInfo f = infoOf(KFileItem(job->statResult(), url));
        f.url = url; // some network places give their own
        return f;
    });
}
Task *KdeFiles::list(const QUrl &folder, bool hidden, QObject *owner)
{
    auto *job = KIO::listDir(folder, KIO::HideProgressInfo, hidden ? KIO::ListJob::ListFlag::IncludeHidden : KIO::ListJob::ListFlags{});
    job->setUiDelegate(nullptr);
    return new JobTask(job, JobTask::Read, owner);
}
Watch *KdeFiles::watch(const QUrl &folder, QWidget *owner) { return new KdeWatch(folder, owner); }
void KdeFiles::describe(FileInfo &file) const
{
    const KFileItem item = itemOf(file);
    file.type = item.mimeComment();
    file.icon = QIcon::fromTheme(item.iconName(), QIcon::fromTheme(QStringLiteral("text-x-generic")));
    file.owner = item.user();
    file.linkTo = item.linkDest();
    file.attributes.clear();
    for (const auto &[has, letter] : {std::pair{!item.isWritable(), u'R'}, {file.hidden, u'H'}, {file.folder, u'D'}, {file.link, u'L'}})
        if (has)
            file.attributes += QChar(letter);
}

Task *KdeFiles::open(const FileInfo &file, QWidget *owner)
{
    if (const QUrl place = placeInLink(file.url); !place.isEmpty())
        return new PlaceTask(place, owner);
    auto *job = file.own.isValid() ? new KIO::OpenUrlJob(itemOf(file).targetUrl(), itemOf(file).mimetype()) : new KIO::OpenUrlJob(file.url);
    // The delegate asks which program to use. The task gives the errors.
    job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::Flags{}, owner->window()));
    auto *task = new JobTask(job, JobTask::Change, owner);
    startSoon(job);
    return task;
}
Task *KdeFiles::openTerminal(const QUrl &folder, QWidget *owner)
{
    auto *job = new KTerminalLauncherJob(QString());
    job->setWorkingDirectory(folder.toLocalFile());
    job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::Flags{}, owner->window()));
    auto *task = new JobTask(job, JobTask::Change, owner);
    startSoon(job);
    return task;
}

namespace {
// KDE writes its entries into a menu that nobody sees. We give them to the menu
// of the user. KDE owns some of them, so all must live together.
class Entries : public QObject
{
public:
    Entries(const QList<FileInfo> &files, QWidget *window, QObject *owner)
        : QObject(owner)
    {
        actions.setItemListProperties(KFileItemListProperties(itemsOf(files)));
        actions.setParentWidget(window);
    }
    QMenu menu; // before the actions, so that it ends after them
    KFileItemActions actions;
};
}
QList<QAction *> KdeFiles::openWithEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner)
{
    auto *e = new Entries(files, window, owner);
    e->actions.insertOpenWithActionsTo(nullptr, &e->menu, {});
    return e->menu.actions();
}
QList<QAction *> KdeFiles::otherEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner)
{
    // Compress, Extract and the others. The program that does the work gives
    // the entry, so it goes when the program goes.
    auto *e = new Entries(files, window, owner);
    e->actions.addActionsTo(&e->menu);
    return e->menu.actions();
}
void KdeFiles::showProperties(const QList<FileInfo> &files, QWidget *owner)
{
    KPropertiesDialog::showDialog(itemsOf(files), owner->window(), false);
}

Task *KdeFiles::makeFolder(const QUrl &folder, const QString &name, QWidget *owner)
{
    const QUrl url = childOf(folder, name);
    auto *job = KIO::mkdir(url);
    KJobWidgets::setWindow(job, owner->window());
    KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Mkdir, {}, url, job);
    return new JobTask(job, JobTask::Change, owner);
}
Task *KdeFiles::rename(const FileInfo &file, const QString &name, QWidget *owner)
{
    const QUrl target = childOf(parentOf(file.url), name);
    auto *job = KIO::moveAs(file.url, target);
    KJobWidgets::setWindow(job, owner->window());
    KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Rename, {file.url}, target, job);
    return new JobTask(job, JobTask::Change, owner, [file, target] {
        KFileItem item = itemOf(file);
        item.setUrl(target);
        item.setName(target.fileName());
        return infoOf(item);
    });
}
Task *KdeFiles::askRename(const QList<FileInfo> &files, QWidget *owner) { return new RenameTask(files, owner); }
Task *KdeFiles::remove(const QList<FileInfo> &files, bool permanently, QWidget *owner)
{
    QList<QUrl> urls;
    for (const FileInfo &f : files) {
        urls.append(f.url);
        // The bin takes only files with a local path. For a file on a server,
        // delete it for ever, after a question. Windows does the same.
        permanently = permanently || !itemOf(f).mostLocalUrl().isLocalFile();
    }
    using Ask = KIO::AskUserActionInterface;
    // KDE asks before a permanent delete, always.
    auto *job = new KIO::DeleteOrTrashJob(urls, permanently ? Ask::Delete : Ask::Trash,
                                          permanently ? Ask::ForceConfirmation : Ask::DefaultConfirmation, nullptr);
    KJobWidgets::setWindow(job, owner->window());
    auto *task = new JobTask(job, JobTask::Change, owner);
    startSoon(job);
    return task;
}

void KdeFiles::putInClipboard(const QList<FileInfo> &files, bool cut)
{
    QList<QUrl> urls, local;
    for (const FileInfo &f : files) {
        urls.append(f.url);
        local.append(itemOf(f).mostLocalUrl());
    }
    auto *data = new QMimeData;
    KUrlMimeData::setUrls(urls, local, data);
    KIO::setClipboardDataCut(data, cut);
    QApplication::clipboard()->setMimeData(data);
}
bool KdeFiles::clipboardHasFiles() const
{
    const QMimeData *d = QApplication::clipboard()->mimeData();
    return d && d->hasUrls();
}
Task *KdeFiles::paste(const QUrl &folder, QWidget *owner)
{
    auto *job = KIO::paste(QApplication::clipboard()->mimeData(), folder);
    KJobWidgets::setWindow(job, owner->window());
    connect(job, &KIO::PasteJob::copyJobStarted, job, [](KIO::CopyJob *c) { KIO::FileUndoManager::self()->recordCopyJob(c); });
    return new JobTask(job, JobTask::Change, owner);
}
bool KdeFiles::canUndo() const { return KIO::FileUndoManager::self()->isUndoAvailable(); }
void KdeFiles::undo() { KIO::FileUndoManager::self()->undo(); }
