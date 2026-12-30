#include "links.h"
#include "asking.h"
#include "guard.h"
#include "jobs.h"
#include "kdefiles.h"
#include "places.h"
#include <KCompositeJob>
#include <KDesktopFile>
#include <KIO/CopyJob>
#include <KIO/DeleteJob>
#include <KIO/FileUndoManager>
#include <KIO/ListJob>
#include <KIO/StatJob>
#include <KIO/StoredTransferJob>
#include <KJobWidgets>
#include <KProtocolManager>
#include <KUrlMimeData>
#include <QDrag>
#include <QDropEvent>
#include <QMimeData>
#include <QPixmap>
#include <QPointer>
#include <QStandardPaths>
#include <QWidget>
#include <sys/stat.h>

static const QString PlacesFormat = QStringLiteral("application/x-sexplorer-places");
static const QString FilesFormat = QStringLiteral("application/x-sexplorer-files"); // "folder" and "right": what the URLs do not tell

QUrl placeInLink(const QUrl &file)
{
    const QString path = file.toLocalFile();
    // KDE opens it on this thread, so it must be a small, normal file.
    if (!path.endsWith(QLatin1String(".desktop")) || !Guard::isFile(path, 64 * 1024))
        return {};
    const QUrl url(KDesktopFile(path).readUrl());
    return Location::isVirtual(url) ? url : QUrl();
}

// A new file, for a list that knows its folder. The name is enough.
static FileInfo madeAt(const QUrl &url)
{
    FileInfo f;
    f.url = url;
    f.name = url.fileName();
    return f;
}
void joinFolders(KIO::CopyJob *job, const QUrl &folder, const Files &files)
{
    const QList<QUrl> from = job->srcUrls();
    job->setWriteIntoExistingDirectories(std::none_of(from.cbegin(), from.cend(), [&](const QUrl &u) { return Location::normal(files.parentOf(u)) == Location::normal(folder); }));
}
void noteFiles(KIO::CopyJob *job, const QUrl &folder, const std::shared_ptr<QList<FileInfo>> &made)
{
    auto note = [made, folder = folder.adjusted(QUrl::StripTrailingSlash)](const QUrl &to) {
        const QUrl url = to.adjusted(QUrl::StripTrailingSlash);
        if (url.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash) == folder)
            made->append(madeAt(url));
    };
    QObject::connect(job, &KIO::CopyJob::copyingDone, job, [note](KIO::Job *, const QUrl &, const QUrl &to) { note(to); });
    QObject::connect(job, &KIO::CopyJob::copyingLinkDone, job, [note](KIO::Job *, const QUrl &, const QString &, const QUrl &to) { note(to); });
}
namespace {
// One link after the other. For each it looks for a free name, as Windows:
// "Downloads - Shortcut", "Downloads - Shortcut (2)", ...
class LinksJob : public KCompositeJob
{
public:
    LinksJob(const QList<Crumb> &places, const QUrl &folder, QWidget *window)
        : m_places(places)
        , m_folder(folder)
    {
        KJobWidgets::setWindow(this, window);
    }
    void start() override { next(); }
    QString errorString() const override { return m_message; }
    QList<FileInfo> made() const { return m_made; }

protected:
    void slotResult(KJob *job) override
    {
        removeSubjob(job);
        if (m_making) {
            if (job->error()) {
                setError(job->error());
                setErrorText(job->errorText());
                m_message = job->errorString();
                emitResult();
                return;
            }
            m_made.append(madeAt(target()));
            m_places.removeFirst();
            m_number = 1;
            next();
        } else if (job->error()) { // the name is free. If the reason is a different one, make() gives it again
            make();
        } else {
            ++m_number;
            next();
        }
    }

private:
    bool isVirtual() const { return Location::isVirtual(m_places.first().url); }
    QUrl target() const
    {
        QString name = m_places.first().name;
        name.replace(QLatin1Char('/'), QLatin1Char('-'));
        name += QStringLiteral(" - Shortcut");
        if (m_number > 1)
            name += QStringLiteral(" (%1)").arg(m_number);
        return childOf(m_folder, isVirtual() ? name + QStringLiteral(".desktop") : name);
    }
    void run(KIO::Job *job)
    {
        KJobWidgets::setWindow(job, KJobWidgets::window(this));
        addSubjob(job);
    }
    void next()
    {
        m_making = false;
        if (m_places.isEmpty())
            emitResult();
        else
            run(KIO::stat(target(), KIO::StatJob::DestinationSide, KIO::StatNoDetails, KIO::HideProgressInfo));
    }
    void make()
    {
        m_making = true;
        const QUrl to = target(), from = m_places.first().url;
        auto *undo = KIO::FileUndoManager::self();
        if (!isVirtual()) {
            auto *job = KIO::linkAs(from, to, KIO::HideProgressInfo);
            job->setUiDelegate(nullptr); // the task gives the error, and KDE asks nothing
            undo->recordCopyJob(job);
            run(job);
            return;
        }
        const QString text = QStringLiteral("[Desktop Entry]\nType=Link\nName=%1\nURL=%2\nIcon=%3\n")
                                 .arg(m_places.first().name, from.toString(), from == Location::recycleBin() ? QStringLiteral("user-trash") : QStringLiteral("sexplorer"));
        auto *job = KIO::storedPut(text.toUtf8(), to, -1, KIO::HideProgressInfo);
        undo->recordJob(KIO::FileUndoManager::Put, {}, to, job);
        run(job);
    }
    QList<Crumb> m_places;
    QUrl m_folder;
    int m_number = 1;
    bool m_making = false; // else it looks at a name
    QList<FileInfo> m_made;
    QString m_message;
};

}

Task *KdeFiles::makeLinks(const QList<QUrl> &places, const QUrl &folder, QWidget *owner)
{
    for (const QUrl &u : places + QList<QUrl>{folder})
        if (const QString why = problemOf(u); !why.isEmpty())
            return new RefusedTask(why, owner);
    QList<Crumb> all;
    for (const QUrl &u : places)
        all.append({Location::isVirtual(u) || u.fileName().isEmpty() ? crumbs(u).last().name : u.fileName(), u});
    auto *job = new LinksJob(all, folder, owner->window());
    auto *task = new JobTask(job, JobTask::Change, owner, [job] { return job->made(); });
    QMetaObject::invokeMethod(job, &KJob::start, Qt::QueuedConnection);
    return task;
}

QMimeData *KdeFiles::dragData(const QList<QUrl> &places)
{
    auto *data = new QMimeData;
    QList<QUrl> folders;
    for (const QUrl &u : places)
        if (!Location::isVirtual(u) && Guard::nameProblem(u).isEmpty())
            folders.append(u);
    if (!folders.isEmpty()) // other programs know no virtual places
        KUrlMimeData::setUrls(folders, folders, data);
    data->setData(PlacesFormat, QUrl::toStringList(places, QUrl::FullyEncoded).join(QLatin1Char('\n')).toUtf8());
    return data;
}
void KdeFiles::drag(const QList<QUrl> &places, const QPixmap &picture, const QPoint &hotSpot, QWidget *source)
{
    auto *drag = new QDrag(source); // Qt deletes it
    drag->setMimeData(dragData(places));
    drag->setPixmap(picture);
    drag->setHotSpot(hotSpot);
    // Wayland has no link action. With that action only, no drop is possible.
    drag->exec(Qt::CopyAction | Qt::LinkAction, Qt::CopyAction);
}
QList<QUrl> KdeFiles::draggedPlaces(const QDropEvent &event) const
{
    const QMimeData *data = event.mimeData();
    if (!data || !data->hasFormat(PlacesFormat))
        return {};
    return QUrl::fromStringList(QString::fromUtf8(data->data(PlacesFormat)).split(QLatin1Char('\n'), Qt::SkipEmptyParts), QUrl::StrictMode);
}

// Files. The programs of Linux share a drag of files as a list of URLs.
bool KdeFiles::sameDrive(const QUrl &a, const QUrl &b) const
{
    if (!a.isLocalFile() || !b.isLocalFile()) // a share is the first part of the path, and only an equal one can move fast
        return a.scheme() == b.scheme() && a.authority() == b.authority() && a.path().section(QLatin1Char('/'), 1, 1) == b.path().section(QLatin1Char('/'), 1, 1);
    return m_places->mountOf(a.toLocalFile()) == m_places->mountOf(b.toLocalFile());
}
Task *KdeFiles::transfer(const QList<QUrl> &files, const QUrl &folder, DropAction action, QWidget *owner)
{
    if (action == DropAction::Link)
        return makeLinks(files, folder, owner);
    for (const QUrl &u : files + QList<QUrl>{folder})
        if (const QString why = problemOf(u); !why.isEmpty())
            return new RefusedTask(why, owner);
    if (files.isEmpty() || action == DropAction::None)
        return new RefusedTask({}, owner);
    auto *job = action == DropAction::Move ? KIO::move(files, folder) : KIO::copy(files, folder);
    joinFolders(job, folder, *this);
    Asking::attach(job, this, owner->window());
    KJobWidgets::setWindow(job, owner->window());
    KIO::FileUndoManager::self()->recordCopyJob(job);
    const auto made = std::make_shared<QList<FileInfo>>();
    noteFiles(job, folder, made);
    return new JobTask(job, JobTask::Change, owner, [made] { return *made; });
}
QMimeData *KdeFiles::filesData(const DraggedFiles &files)
{
    auto *data = new QMimeData;
    QList<QUrl> good, local;
    for (const QUrl &u : files.urls) {
        good.append(u);
        local.append(u.isLocalFile() ? u : KFileItem(u, QString(), KFileItem::Unknown).mostLocalUrl());
    }
    KUrlMimeData::setUrls(good, local, data);
    QByteArrayList more;
    if (files.oneFolder)
        more << "folder";
    if (files.rightButton)
        more << "right";
    data->setData(FilesFormat, more.join(' '));
    return data;
}
void KdeFiles::dragFiles(const DraggedFiles &files, const QPixmap &picture, const QPoint &hotSpot, QWidget *source)
{
    // Without this file, the user would think that all of them moved.
    for (const QUrl &u : files.urls)
        if (const QString why = problemOf(u); !why.isEmpty()) {
            tell(why, source->window());
            return;
        }
    auto *drag = new QDrag(source); // Qt deletes it
    drag->setMimeData(filesData(files));
    drag->setPixmap(picture);
    drag->setHotSpot(hotSpot);
    // The target does the work, and we never delete a file after a drag.
    drag->exec(Qt::CopyAction | Qt::MoveAction | Qt::LinkAction, Qt::CopyAction);
}
const QObject *KdeFiles::dataOf(const QDropEvent &event) const { return event.mimeData(); }
DraggedFiles KdeFiles::draggedFiles(const QDropEvent &event) const
{
    const QMimeData *data = event.mimeData();
    if (!data || data->hasFormat(PlacesFormat) || !data->hasUrls())
        return {};
    // A move asks many times during a drag, and the data does not change. A drop reads it again.
    static QPointer<const QMimeData> last;
    static DraggedFiles kept;
    if (event.type() == QEvent::DragMove && last == data)
        return kept;
    QList<QUrl> urls;
    QSet<QUrl> parents;
    QString scheme;
    for (const QUrl &u : KUrlMimeData::urlsFromMimeData(data)) {
        // A page of the web is no file. A program can also give a text that is no URL.
        if (!u.isValid() || u.isRelative() || Location::isVirtual(u) || (u.scheme() != scheme && !(KProtocolManager::supportsListing(u) && KProtocolManager::supportsReading(u))))
            return {};
        scheme = u.scheme();
        urls.append(Location::normal(u));
        parents.insert(Location::normal(parentOf(u)));
    }
    kept = DraggedFiles(urls, parents);
    const QByteArrayList more = data->data(FilesFormat).split(' ');
    kept.oneFolder = urls.size() == 1 && more.contains("folder");
    kept.rightButton = more.contains("right");
    last = data;
    return kept;
}
