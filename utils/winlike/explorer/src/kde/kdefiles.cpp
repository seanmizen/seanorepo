#include "kdefiles.h"
#include "asking.h"
#include "bin.h"
#include "disks.h"
#include "guard.h"
#include "jobs.h"
#include "links.h"
#include "places.h"
#include "thumbnails.h"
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
#include <KIO/StoredTransferJob>
#include <KJobUiDelegate>
#include <KJobWidgets>
#include <KPropertiesDialog>
#include <KTerminalLauncherJob>
#include <KUrlMimeData>
#include <QApplication>
#include <QClipboard>
#include <QFileInfo>
#include <QDir>
#include <QMenu>
#include <QMessageBox>
#include <QMimeData>
#include <QMimeDatabase>
#include <QStandardPaths>
#include <QTimeZone>
#include <algorithm>
#include <functional>
#include <memory>
#include <sys/stat.h>

FileInfo infoOf(const KFileItem &item)
{
    FileInfo f;
    f.url = item.url();
    f.name = item.name();
    f.label = Location::shownName(item.text());
    f.folder = item.isDir();
    f.hidden = item.isHidden();
    f.link = item.isLink();
    f.target = item.targetUrl();
    f.size = item.size();
    // KFileItem::time() makes a local time, which is slow for 40,000 files.
    const KIO::UDSEntry e = item.entry();
    auto time = [&e](uint field) {
        const long long t = e.numberValue(field, -1);
        return t < 0 ? QDateTime() : QDateTime::fromSecsSinceEpoch(t, QTimeZone::UTC);
    };
    f.modified = time(KIO::UDSEntry::UDS_MODIFICATION_TIME);
    f.created = time(KIO::UDSEntry::UDS_CREATION_TIME);
    f.accessed = time(KIO::UDSEntry::UDS_ACCESS_TIME);
    f.own = QVariant::fromValue(item);
    if (Bin::holds(f.url))
        Bin::fill(f, item);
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

QString KdeFiles::problemOf(const QUrl &url) const { return Guard::nameProblem(url); }
static QString problemOf(const QList<FileInfo> &files)
{
    for (const FileInfo &f : files)
        if (const QString why = Guard::nameProblem(f.url); !why.isEmpty())
            return why;
    return {};
}
// For the work whose errors the system shows (files.h).
void tell(const QString &why, QWidget *window)
{
    auto *b = new QMessageBox(QMessageBox::Warning, QStringLiteral("sean's explorer"), why, QMessageBox::Ok, window);
    b->setTextFormat(Qt::PlainText);
    b->setAttribute(Qt::WA_DeleteOnClose);
    b->open();
}
static Task *refuse(const QString &why, QWidget *owner)
{
    tell(why, owner->window());
    return new RefusedTask(why, owner);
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
    , m_places(new Places(this))
    , m_disks(new Disks(this))
    , m_thumbnails(new Thumbnails(this))
{
    connect(m_disks, &Disks::changed, this, &Files::placesChanged);
    connect(m_places, &Places::changed, this, &Files::placesChanged);
    connect(QApplication::clipboard(), &QClipboard::dataChanged, this, &Files::clipboardChanged);
    connect(KIO::FileUndoManager::self(), &KIO::FileUndoManager::undoAvailable, this, &Files::undoChanged);
    connect(KIO::FileUndoManager::self(), &KIO::FileUndoManager::undoJobFinished, this, [this] {
        if (std::exchange(m_undoing, false) && canUndo())
            undo();
    }, Qt::QueuedConnection);
}
Suggestions *KdeFiles::suggestions(QObject *owner) { return new KdeSuggestions(owner); }

Task *KdeFiles::look(const QUrl &url, QWidget *owner)
{
    if (const QString why = problemOf(url); !why.isEmpty())
        return new RefusedTask(why, owner);
    auto *job = KIO::stat(url, KIO::StatJob::SourceSide, KIO::StatDefaultDetails, KIO::HideProgressInfo);
    KJobWidgets::setWindow(job, owner->window());
    return new JobTask(job, JobTask::Read, owner, [job, url] {
        FileInfo f = infoOf(KFileItem(job->statResult(), url));
        f.url = url; // some network places give their own
        return QList{f};
    });
}
Task *KdeFiles::list(const QUrl &folder, bool hidden, QObject *owner)
{
    if (const QString why = problemOf(folder); !why.isEmpty())
        return new RefusedTask(why, owner);
    auto *job = KIO::listDir(folder, KIO::HideProgressInfo, hidden ? KIO::ListJob::ListFlag::IncludeHidden : KIO::ListJob::ListFlags{});
    job->setUiDelegate(nullptr);
    return new JobTask(job, JobTask::Read, owner, {}, hidden);
}
Watch *KdeFiles::watch(const QUrl &folder, QWidget *owner)
{
    if (folder == Location::recycleBin())
        return new KdeWatch(Bin::url(), owner);
    if (folder.isLocalFile())
        m_places->learn(folder.toLocalFile());
    return new KdeWatch(folder, owner);
}

namespace {
struct Kind {
    QString type; // empty: the name does not say
    QIcon icon;
};
}
static QIcon iconOf(const QString &name)
{
    const QIcon i = QIcon::fromTheme(name);
    return i.isNull() ? QIcon::fromTheme(QStringLiteral("text-x-generic")) : i;
}
// As in Windows, the end of the name gives the type. One answer is enough for
// each ending. The last two parts count, because of "tar.gz".
static const Kind &kindOf(const FileInfo &file)
{
    static QHash<QString, Kind> known;
    static const Kind unknown;
    if (file.folder || file.link)
        return unknown;
    const qsizetype dot = file.name.lastIndexOf(QLatin1Char('.'));
    const qsizetype before = dot > 0 ? file.name.lastIndexOf(QLatin1Char('.'), dot - 1) : -1;
    const QString end = dot <= 0 ? file.name : file.name.mid(before > 0 ? before : dot);
    if (const auto it = known.constFind(end); it != known.constEnd())
        return *it;
    if (known.size() > 5000) // names without an ending, in a very large folder
        known.clear();
    const QMimeType m = QMimeDatabase().mimeTypeForFile(dot <= 0 ? end : QLatin1Char('x') + end, QMimeDatabase::MatchExtension);
    return *known.insert(end, m.isDefault() ? Kind() : Kind{m.comment(), iconOf(m.iconName())});
}
// KDE asks the system for the name of the user each time, for each file.
static QString nameOf(const KFileItem &item, uint field, QString (KFileItem::*read)() const, QHash<long long, QString> &known)
{
    const long long id = item.entry().numberValue(field, -1);
    if (id < 0)
        return (item.*read)();
    QString &name = known[id];
    if (name.isEmpty())
        name = (item.*read)();
    return name;
}
QString KdeFiles::typeFromName(const FileInfo &file) const { return kindOf(file).type; }
void KdeFiles::describe(FileInfo &file) const
{
    const KFileItem item = itemOf(file);
    const Kind kind = kindOf(file);
    // KDE reads the file if the name does not say. A .desktop file has its own icon.
    const bool named = !kind.type.isEmpty();
    file.type = named ? kind.type : item.mimeComment();
    file.icon = named && !file.name.endsWith(QLatin1String(".desktop")) ? kind.icon : iconOf(item.iconName());
    static QHash<long long, QString> users, groups;
    file.owner = nameOf(item, KIO::UDSEntry::UDS_LOCAL_USER_ID, &KFileItem::user, users);
    file.group = nameOf(item, KIO::UDSEntry::UDS_LOCAL_GROUP_ID, &KFileItem::group, groups);
    file.permissions = item.permissionsString();
    file.linkTo = Location::shownName(item.linkDest());
    file.attributes.clear();
    // R is a mark on the file, as in Windows, and not "you cannot write it". That
    // question goes to the disk each time.
    for (const auto &[has, letter] : {std::pair{!(item.permissions() & S_IWUSR), u'R'}, {file.hidden, u'H'}, {file.folder, u'D'}, {file.link, u'L'}})
        if (has)
            file.attributes += QChar(letter);
}

namespace {
class DiskTask : public Task
{
public:
    DiskTask(Disks *disks, int number, bool mount, QObject *owner)
        : Task(owner)
    {
        connect(disks, &Disks::answered, this, [this, number, mount](int n, Disks::Answer a, const QString &path, const QString &error) {
            if (n != number)
                return;
            if (mount && a == Disks::Answer::Good) {
                FileInfo f;
                f.url = f.target = Location::normal(QUrl::fromLocalFile(path));
                f.folder = true;
                Q_EMIT found({f});
            }
            finish(a == Disks::Answer::Good ? End::Good : a == Disks::Answer::Cancelled ? End::Cancelled : End::Failed, error);
        });
    }

protected:
    void stop() override {} // the system does it to the end
};
}
Task *KdeFiles::eject(const FileInfo &disk, QWidget *owner) { return new DiskTask(m_disks, m_disks->eject(disk.own.toString()), false, owner); }
Task *KdeFiles::open(const FileInfo &file, QWidget *owner)
{
    if (file.place && file.target.isEmpty())
        return new DiskTask(m_disks, m_disks->mount(file.own.toString()), true, owner);
    if (const QString why = problemOf(file.url); !why.isEmpty())
        return new RefusedTask(why, owner);
    // KDE and the programs would wait for a pipe, or read a device without an end.
    const QString path = file.url.toLocalFile();
    if (!path.isEmpty() && QFileInfo::exists(path) && !QFileInfo(path).isDir() && !Guard::isFile(path, std::numeric_limits<qint64>::max()))
        return new RefusedTask(QStringLiteral("'%1' is not a normal file. It is a pipe, a socket or a device, so it cannot open.").arg(Location::shownName(file.url.fileName())), owner);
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
    if (const QString why = problemOf(folder); !why.isEmpty())
        return new RefusedTask(why, owner);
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
    if (!::problemOf(files).isEmpty())
        return {};
    auto *e = new Entries(files, window, owner);
    e->actions.insertOpenWithActionsTo(nullptr, &e->menu, {});
    return e->menu.actions();
}
QList<QAction *> KdeFiles::otherEntries(const QList<FileInfo> &files, QWidget *window, QObject *owner)
{
    if (!::problemOf(files).isEmpty())
        return {};
    // Compress, Extract and the others. The program that does the work gives
    // the entry, so it goes when the program goes.
    auto *e = new Entries(files, window, owner);
    e->actions.addActionsTo(&e->menu);
    return e->menu.actions();
}
void KdeFiles::showProperties(const QList<FileInfo> &files, QWidget *owner)
{
    if (const QString why = ::problemOf(files); !why.isEmpty()) {
        tell(why, owner->window());
        return;
    }
    KPropertiesDialog::showDialog(itemsOf(files), owner->window(), false);
}

Task *KdeFiles::makeFolder(const QUrl &folder, const QString &name, QWidget *owner)
{
    if (const QString why = problemOf(folder); !why.isEmpty())
        return new RefusedTask(why, owner);
    const QUrl url = childOf(folder, name);
    auto *job = KIO::mkdir(url);
    KJobWidgets::setWindow(job, owner->window());
    KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Mkdir, {}, url, job);
    return new JobTask(job, JobTask::Change, owner);
}
QList<FileInfo> KdeFiles::templates() const
{
    FileInfo text;
    text.label = QStringLiteral("Text Document");
    text.name = QStringLiteral("New Text Document.txt");
    text.icon = QIcon::fromTheme(QStringLiteral("text-plain"));
    return QList<FileInfo>{text} + m_templates;
}
void KdeFiles::refreshTemplates()
{
    // Each desktop of Linux uses this folder. Without a setting it is the home folder.
    const QString path = QStandardPaths::writableLocation(QStandardPaths::TemplatesLocation);
    if (m_templatesTask || path.isEmpty() || QDir::cleanPath(path) == QDir::homePath())
        return;
    m_templatesTask = list(QUrl::fromLocalFile(path), false, this);
    auto all = std::make_shared<QList<FileInfo>>();
    connect(m_templatesTask, &Task::found, this, [this, all](const QList<FileInfo> &files) {
        for (FileInfo f : files) {
            if (f.folder || f.link || !problemOf(f.url).isEmpty())
                continue;
            describe(f);
            if (const qsizetype dot = f.label.lastIndexOf(QLatin1Char('.')); dot > 0)
                f.label.truncate(dot);
            all->append(f);
        }
    });
    connect(m_templatesTask, &Task::done, this, [this, all] { // no such folder: no templates
        std::sort(all->begin(), all->end(), [](const FileInfo &a, const FileInfo &b) { return Location::compareNames(a.name, b.name) < 0; });
        m_templates = *all;
        Q_EMIT templatesChanged();
    });
}
Task *KdeFiles::makeFile(const QUrl &folder, const FileInfo &from, const QString &name, QWidget *owner)
{
    for (const QUrl &u : {folder, from.url})
        if (const QString why = problemOf(u); !why.isEmpty())
            return new RefusedTask(why, owner);
    const QUrl to = childOf(folder, name);
    auto *undo = KIO::FileUndoManager::self();
    KIO::Job *job = nullptr;
    if (from.url.isEmpty()) {
        job = KIO::storedPut(QByteArray(), to, -1, KIO::HideProgressInfo);
        undo->recordJob(KIO::FileUndoManager::Put, {}, to, job);
    } else {
        auto *copy = KIO::copyAs(from.url, to, KIO::HideProgressInfo);
        undo->recordCopyJob(copy);
        job = copy;
    }
    KJobWidgets::setWindow(job, owner->window());
    return new JobTask(job, JobTask::Change, owner);
}
Task *KdeFiles::rename(const FileInfo &file, const QString &name, QWidget *owner)
{
    if (const QString why = problemOf(file.url); !why.isEmpty())
        return refuse(why, owner);
    const QUrl target = childOf(parentOf(file.url), name);
    auto *job = KIO::moveAs(file.url, target);
    Asking::attach(job, this, owner->window());
    KJobWidgets::setWindow(job, owner->window());
    KIO::FileUndoManager::self()->recordJob(KIO::FileUndoManager::Rename, {file.url}, target, job);
    return new JobTask(job, JobTask::Change, owner, [file, target] {
        KFileItem item = itemOf(file);
        item.setUrl(target);
        item.setName(target.fileName());
        return QList{infoOf(item)};
    });
}
namespace {
class RenameAllTask : public Task
{
public:
    // `step` renames the file with this number. `good` runs after each good one.
    RenameAllTask(qsizetype count, std::function<Task *(qsizetype)> step, std::function<void(qsizetype)> good, QWidget *owner)
        : Task(owner), m_count(count), m_step(std::move(step)), m_good(std::move(good))
    {
        QMetaObject::invokeMethod(this, [this] { next(); }, Qt::QueuedConnection);
    }

protected:
    void stop() override { m_count = 0; }

private:
    void next()
    {
        if (m_at >= m_count)
            return end(End::Good, {});
        Task *task = m_step(m_at);
        connect(task, &Task::found, this, [this](const QList<FileInfo> &now) { m_done.append(now); });
        connect(task, &Task::done, this, [this](End how, const QString &error) {
            if (how != End::Good)
                return end(how, error);
            m_good(m_at++);
            next();
        });
    }
    void end(End how, const QString &error)
    {
        const QPointer<RenameAllTask> here(this); // a slot can delete this
        if (!m_done.isEmpty())
            Q_EMIT found(m_done);
        if (here)
            finish(how, error);
    }
    qsizetype m_count, m_at = 0;
    std::function<Task *(qsizetype)> m_step;
    std::function<void(qsizetype)> m_good;
    QList<FileInfo> m_done;
};
}
Task *KdeFiles::renameAll(const QList<FileInfo> &files, const QStringList &names, QWidget *owner)
{
    if (const QString why = ::problemOf(files); !why.isEmpty())
        return refuse(why, owner);
    return new RenameAllTask(qMin(files.size(), names.size()), [this, files, names, owner](qsizetype i) { return rename(files[i], names[i], owner); },
                             [this](qsizetype i) {
                                 if (i > 0)
                                     m_joined.insert(KIO::FileUndoManager::self()->currentCommandSerialNumber());
                             }, owner);
}
Task *KdeFiles::askRename(const QList<FileInfo> &files, QWidget *owner)
{
    if (const QString why = ::problemOf(files); !why.isEmpty())
        return refuse(why, owner);
    return new RenameTask(files, owner);
}
Task *KdeFiles::remove(const QList<FileInfo> &files, bool permanently, QWidget *owner)
{
    if (const QString why = ::problemOf(files); !why.isEmpty())
        return refuse(why, owner);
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

Task *KdeFiles::restore(const QList<FileInfo> &files, QWidget *owner)
{
    if (const QString why = ::problemOf(files); !why.isEmpty())
        return new RefusedTask(why, owner);
    QList<RestoreJob::Step> steps;
    for (const FileInfo &f : files)
        if (Bin::holds(f.url) && !f.original.isEmpty())
            steps.append({f.url, f.original});
    auto *job = new RestoreJob(steps, this, owner->window());
    auto *task = new JobTask(job, JobTask::Change, owner);
    startSoon(job);
    return task;
}
Task *KdeFiles::emptyBin(QWidget *owner)
{
    using Ask = KIO::AskUserActionInterface;
    auto *job = new KIO::DeleteOrTrashJob({}, Ask::EmptyTrash, Ask::ForceConfirmation, nullptr);
    KJobWidgets::setWindow(job, owner->window());
    auto *task = new JobTask(job, JobTask::Change, owner);
    startSoon(job);
    return task;
}
void KdeFiles::putInClipboard(const QList<FileInfo> &files, bool cut)
{
    if (const QString why = ::problemOf(files); !why.isEmpty()) {
        tell(why, QApplication::activeWindow());
        return;
    }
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
    if (const QString why = problemOf(folder); !why.isEmpty())
        return refuse(why, owner);
    auto *job = KIO::paste(QApplication::clipboard()->mimeData(), folder);
    KJobWidgets::setWindow(job, owner->window());
    const auto made = std::make_shared<QList<FileInfo>>();
    connect(job, &KIO::PasteJob::copyJobStarted, job, [this, folder, made, window = QPointer<QWidget>(owner->window())](KIO::CopyJob *c) {
        joinFolders(c, folder, *this);
        if (window)
            Asking::attach(c, this, window);
        KIO::FileUndoManager::self()->recordCopyJob(c);
        noteFiles(c, folder, made);
    });
    return new JobTask(job, JobTask::Change, owner, [made] { return *made; });
}
bool KdeFiles::canUndo() const { return KIO::FileUndoManager::self()->isUndoAvailable(); }
void KdeFiles::undo()
{
    auto *all = KIO::FileUndoManager::self();
    m_undoing = m_joined.remove(all->currentCommandSerialNumber());
    all->undo();
}
