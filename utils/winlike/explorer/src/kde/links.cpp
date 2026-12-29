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
#include <QMimeDatabase>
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

namespace {
// One new file after the other: a link to each place, or a copy of each file. For
// each it looks for a free name, as Windows: "Downloads - Shortcut",
// "Downloads - Shortcut (2)", "notes - Copy.txt", "notes - Copy (2).txt", ...
class NewNamesJob : public KCompositeJob
{
public:
    enum What { Links, Copies };
    NewNamesJob(What what, const QList<Crumb> &places, const QUrl &folder, QWidget *window)
        : m_what(what)
        , m_places(places)
        , m_folder(folder)
    {
        KJobWidgets::setWindow(this, window);
    }
    void start() override { next(); }

protected:
    void slotResult(KJob *job) override
    {
        removeSubjob(job);
        if (m_step == Source) {
            // A folder has no end such as ".txt". If this fails, the copy gives the error.
            m_isFolder = !job->error() && static_cast<KIO::StatJob *>(job)->statResult().isDir();
            look();
        } else if (m_step == Make) {
            if (job->error()) {
                setError(job->error());
                setErrorText(job->errorText());
                m_message = job->errorString();
                emitResult();
                return;
            }
            m_places.removeFirst();
            m_number = 1;
            next();
        } else if (job->error()) { // the name is free. If the reason is a different one, make() gives it again
            make();
        } else {
            ++m_number;
            look();
        }
    }

public:
    QString errorString() const override { return m_message; }

private:
    bool isVirtual() const { return Location::isVirtual(m_places.first().url); }
    QUrl target() const
    {
        QString name = m_places.first().name, end;
        name.replace(QLatin1Char('/'), QLatin1Char('-'));
        if (m_what == Copies && !m_isFolder) { // the number goes before ".txt" and before ".tar.gz"
            if (const QString known = QMimeDatabase().suffixForFileName(name); !known.isEmpty())
                end = QLatin1Char('.') + known;
            else if (const qsizetype dot = name.lastIndexOf(QLatin1Char('.')); dot > 0)
                end = name.mid(dot);
            if (end.size() < name.size() && name.endsWith(end, Qt::CaseInsensitive)) {
                end = name.right(end.size());
                name.chop(end.size());
            } else {
                end.clear();
            }
        }
        name += m_what == Links ? QStringLiteral(" - Shortcut") : QStringLiteral(" - Copy");
        if (m_number > 1)
            name += QStringLiteral(" (%1)").arg(m_number);
        return childOf(m_folder, name + (m_what == Links && isVirtual() ? QStringLiteral(".desktop") : end));
    }
    void run(KIO::Job *job)
    {
        KJobWidgets::setWindow(job, KJobWidgets::window(this));
        addSubjob(job);
    }
    void next()
    {
        if (m_places.isEmpty()) {
            emitResult();
            return;
        }
        if (m_what == Copies) {
            m_step = Source;
            run(KIO::stat(m_places.first().url, KIO::StatJob::SourceSide, KIO::StatBasic, KIO::HideProgressInfo));
        } else {
            look();
        }
    }
    void look()
    {
        m_step = Name;
        run(KIO::stat(target(), KIO::StatJob::DestinationSide, KIO::StatNoDetails, KIO::HideProgressInfo));
    }
    void make()
    {
        m_step = Make;
        const QUrl to = target();
        auto *undo = KIO::FileUndoManager::self();
        if (m_what == Copies || !isVirtual()) {
            auto *job = m_what == Copies ? KIO::copyAs(m_places.first().url, to) : KIO::linkAs(m_places.first().url, to, KIO::HideProgressInfo);
            if (m_what == Links)
                job->setUiDelegate(nullptr); // the task gives the error, and KDE asks nothing
            undo->recordCopyJob(job);
            run(job);
            return;
        }
        const QString text = QStringLiteral("[Desktop Entry]\nType=Link\nName=%1\nURL=%2\nIcon=%3\n")
                                 .arg(m_places.first().name, m_places.first().url.toString(), m_places.first().url == Location::recycleBin() ? QStringLiteral("user-trash") : QStringLiteral("sexplorer"));
        auto *job = KIO::storedPut(text.toUtf8(), to, -1, KIO::HideProgressInfo);
        undo->recordJob(KIO::FileUndoManager::Put, {}, to, job);
        run(job);
    }
    const What m_what;
    QList<Crumb> m_places;
    QUrl m_folder;
    int m_number = 1;
    enum { Source, Name, Make } m_step = Name;
    bool m_isFolder = false;
    QString m_message;
};

// Finds the links to the bin on the desktop, and then makes one or deletes them.
// KIO reads the files, so no disk stops the window.
class BinLinkJob : public KCompositeJob
{
public:
    enum What { Look, On, Off };
    BinLinkJob(What what, const Crumb &bin, const QUrl &desktop, QWidget *window)
        : m_what(what)
        , m_bin(bin)
        , m_desktop(desktop)
    {
        KJobWidgets::setWindow(this, window);
    }
    bool isThere() const { return m_there; }
    QString errorString() const override { return m_message; }
    void start() override
    {
        auto *list = KIO::listDir(m_desktop, KIO::HideProgressInfo);
        connect(list, &KIO::ListJob::entries, this, [this](KIO::Job *, const KIO::UDSEntryList &all) {
            for (const KIO::UDSEntry &e : all) {
                const QString name = e.stringValue(KIO::UDSEntry::UDS_NAME);
                // Our links are small. A program, a folder or a symbolic link is none.
                if (name.endsWith(QLatin1String(".desktop")) && !e.isDir() && !e.isLink() && e.numberValue(KIO::UDSEntry::UDS_FILE_TYPE) == S_IFREG
                    && e.numberValue(KIO::UDSEntry::UDS_SIZE) <= 4096)
                    m_files.append(childOf(m_desktop, name));
            }
        });
        run(list);
    }

protected:
    void slotResult(KJob *job) override
    {
        removeSubjob(job);
        if (m_step == Change) {
            if (job->error()) {
                setError(job->error());
                setErrorText(job->errorText());
                m_message = job->errorString();
            } else {
                m_there = m_what == On;
            }
            emitResult();
            return;
        }
        if (m_step == Read && !job->error()) {
            const QByteArrayList lines = static_cast<KIO::StoredTransferJob *>(job)->data().split('\n');
            if (lines.contains("Type=Link") && lines.contains("URL=" + m_bin.url.toEncoded()))
                m_links.append(m_files.first());
        }
        if (m_step == Read)
            m_files.removeFirst();
        m_step = Read;
        if (!m_files.isEmpty()) {
            run(KIO::storedGet(m_files.first(), KIO::NoReload, KIO::HideProgressInfo));
            return;
        }
        m_there = !m_links.isEmpty();
        if (m_what == Look || (m_what == On) == m_there) {
            emitResult();
            return;
        }
        m_step = Change;
        if (m_what == Off) {
            run(KIO::del(m_links, KIO::HideProgressInfo));
        } else {
            auto *make = new NewNamesJob(NewNamesJob::Links, {m_bin}, m_desktop, KJobWidgets::window(this));
            addSubjob(make);
            make->start();
        }
    }

private:
    void run(KIO::Job *job)
    {
        job->setUiDelegate(nullptr); // the task gives the error
        addSubjob(job);
    }
    const What m_what;
    const Crumb m_bin;
    const QUrl m_desktop;
    QList<QUrl> m_files, m_links;
    enum { List, Read, Change } m_step = List;
    bool m_there = false;
    QString m_message;
};
QUrl desktopFolder() { return QUrl::fromLocalFile(QStandardPaths::writableLocation(QStandardPaths::DesktopLocation)); }
}

void KdeFiles::lookForBinOnDesktop()
{
    auto *job = new BinLinkJob(BinLinkJob::Look, crumbs(Location::recycleBin()).last(), desktopFolder(), nullptr);
    connect(job, &KJob::result, this, [this, job] {
        m_binOnDesktop = job->isThere();
        Q_EMIT binOnDesktopChanged();
    });
    job->start();
}
Task *KdeFiles::putBinOnDesktop(bool on, QWidget *owner)
{
    auto *job = new BinLinkJob(on ? BinLinkJob::On : BinLinkJob::Off, crumbs(Location::recycleBin()).last(), desktopFolder(), owner->window());
    connect(job, &KJob::result, this, [this, job] {
        m_binOnDesktop = job->isThere();
        Q_EMIT binOnDesktopChanged();
    });
    auto *task = new JobTask(job, JobTask::Change, owner);
    QMetaObject::invokeMethod(job, &KJob::start, Qt::QueuedConnection);
    return task;
}
Task *KdeFiles::makeLinks(const QList<QUrl> &places, const QUrl &folder, QWidget *owner)
{
    for (const QUrl &u : places + QList<QUrl>{folder})
        if (const QString why = problemOf(u); !why.isEmpty())
            return new RefusedTask(why, owner);
    QList<Crumb> all;
    for (const QUrl &u : places)
        all.append({Location::isVirtual(u) || u.fileName().isEmpty() ? crumbs(u).last().name : u.fileName(), u});
    auto *job = new NewNamesJob(NewNamesJob::Links, all, folder, owner->window());
    auto *task = new JobTask(job, JobTask::Change, owner);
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
    const QUrl to = Location::normal(folder);
    const bool here = std::all_of(files.cbegin(), files.cend(), [&](const QUrl &u) { return Location::normal(parentOf(u)) == to; });
    if (here && action == DropAction::Copy) {
        QList<Crumb> all;
        for (const QUrl &u : files)
            all.append({u.fileName(), u});
        auto *job = new NewNamesJob(NewNamesJob::Copies, all, folder, owner->window());
        auto *task = new JobTask(job, JobTask::Change, owner);
        QMetaObject::invokeMethod(job, &KJob::start, Qt::QueuedConnection);
        return task;
    }
    auto *job = action == DropAction::Move ? KIO::move(files, folder) : KIO::copy(files, folder);
    job->setWriteIntoExistingDirectories(true);
    Asking::attach(job, this, owner->window());
    KJobWidgets::setWindow(job, owner->window());
    KIO::FileUndoManager::self()->recordCopyJob(job);
    return new JobTask(job, JobTask::Change, owner);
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
