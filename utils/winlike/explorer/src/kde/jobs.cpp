#include "jobs.h"
#include "guard.h"
#include "kdefiles.h"
#include <KDirWatch>
#include <KFileItem>
#include <KIO/Global>
#include <KIO/ListJob>
#include <KIO/RenameFileDialog>
#include <QFileInfo>
#include <QWidget>

static QList<FileInfo> infos(const KFileItemList &items)
{
    QList<FileInfo> out;
    out.reserve(items.size());
    for (const KFileItem &i : items)
        out.append(infoOf(i));
    return out;
}

JobTask::JobTask(KJob *job, Kind kind, QObject *owner, std::function<QList<FileInfo>()> result, bool hiddenToo)
    : Task(owner)
    , m_job(job)
    , m_kind(kind)
{
    connect(job, &KJob::result, this, [this, job, result] {
        if (job->error()) {
            const bool byUser = job->error() == KJob::KilledJobError || job->error() == int(KIO::ERR_USER_CANCELED);
            finish(byUser ? End::Cancelled : End::Failed, byUser ? QString() : job->errorString());
            return;
        }
        const QPointer<JobTask> here(this); // a slot can delete this
        if (const QList<FileInfo> files = result ? result() : QList<FileInfo>(); !files.isEmpty())
            Q_EMIT found(files);
        if (here)
            finish(End::Good);
    });
    if (auto *l = qobject_cast<KIO::ListJob *>(job)) {
        const QUrl folder = l->url();
        // KIO knows only the names that start with a dot. The folder view obeys the
        // file ".hidden" too, so each other list must do the same.
        const QSet<QString> names = folder.isLocalFile() ? Guard::hiddenNames(folder.toLocalFile()) : QSet<QString>();
        connect(l, &KIO::ListJob::entries, this, [this, folder, hiddenToo, names](KIO::Job *, const KIO::UDSEntryList &list) {
            QList<FileInfo> files;
            for (const KIO::UDSEntry &e : list) {
                const QString name = e.stringValue(KIO::UDSEntry::UDS_NAME);
                if (name == QLatin1String(".") || name == QLatin1String("..") || (!hiddenToo && names.contains(name)))
                    continue;
                files.append(infoOf(KFileItem(e, folder, true, true)));
                if (names.contains(name))
                    files.last().hidden = true;
            }
            if (!files.isEmpty())
                Q_EMIT found(files);
        });
    }
}
JobTask::~JobTask()
{
    if (m_kind == Read)
        stop();
}
void JobTask::stop()
{
    if (KJob *job = std::exchange(m_job, nullptr)) {
        job->disconnect(this);
        job->kill(KJob::Quietly);
    }
}

RenameTask::RenameTask(const QList<FileInfo> &files, QWidget *owner)
    : Task(owner)
{
    KFileItemList items;
    for (const FileInfo &f : files)
        items.append(itemOf(f));
    auto *d = new KIO::RenameFileDialog(items, owner->window());
    m_dialog = d;
    d->setAttribute(Qt::WA_DeleteOnClose);
    connect(d, &KIO::RenameFileDialog::renamingFinished, this, [this] { finish(End::Good); });
    connect(d, &QObject::destroyed, this, [this] { finish(End::Cancelled); });
    d->open();
}
void RenameTask::stop() { delete m_dialog; }

PlaceTask::PlaceTask(const QUrl &place, QObject *owner)
    : Task(owner)
{
    QMetaObject::invokeMethod(this, [this, place] {
        FileInfo f;
        f.url = f.target = place;
        f.folder = true;
        const QPointer<PlaceTask> here(this); // a slot can delete this
        Q_EMIT found({f});
        if (here)
            finish(End::Good);
    }, Qt::QueuedConnection);
}

RefusedTask::RefusedTask(const QString &why, QObject *owner)
    : Task(owner)
{
    QMetaObject::invokeMethod(this, [this, why] { finish(End::Failed, why); }, Qt::QueuedConnection);
}

KdeWatch::KdeWatch(const QUrl &folder, QWidget *owner)
    : Watch(owner)
    , m_folder(folder)
{
    m_lister.setAutoErrorHandlingEnabled(false);
    m_lister.setMainWindow(owner->window());
    m_lister.setShowHiddenFiles(true); // the view hides them
    connect(&m_lister, &KCoreDirLister::clear, this, &Watch::reset);
    connect(&m_lister, &KCoreDirLister::itemsAdded, this, [this](const QUrl &, const KFileItemList &items) { Q_EMIT added(infos(items)); });
    connect(&m_lister, &KCoreDirLister::itemsDeleted, this, [this](const KFileItemList &items) { Q_EMIT removed(items.urlList()); });
    connect(&m_lister, &KCoreDirLister::refreshItems, this, [this](const QList<QPair<KFileItem, KFileItem>> &items) {
        QList<std::pair<QUrl, FileInfo>> out;
        for (const auto &[before, now] : items)
            out.append({before.url(), infoOf(now)});
        Q_EMIT changed(out);
    });
    connect(&m_lister, qOverload<>(&KCoreDirLister::completed), this, &Watch::done);
    connect(&m_lister, &KCoreDirLister::jobError, this, [this](KIO::Job *job) { Q_EMIT failed(job->errorString()); });
    if (const QString why = Guard::nameProblem(folder); !why.isEmpty()) {
        QMetaObject::invokeMethod(this, [this, why] { Q_EMIT failed(why); }, Qt::QueuedConnection);
        return;
    }
    m_soon.setSingleShot(true);
    m_soon.setInterval(500);
    connect(&m_soon, &QTimer::timeout, this, &KdeWatch::reload);
    // The lister gets this too, and reads the folder again a moment later.
    connect(KDirWatch::self(), &KDirWatch::dirty, this, [this](const QString &path) {
        const QString folder = m_folder.toLocalFile();
        if (folder.isEmpty() || (path != folder && QFileInfo(path).path() != folder))
            return;
        if (m_simple)
            m_soon.start();
        else if (!isSafe())
            start(true);
    });
    start(false);
}
bool KdeWatch::isSafe() const { return !m_folder.isLocalFile() || Guard::hiddenListIsSafe(m_folder.toLocalFile()); }
void KdeWatch::start(bool again)
{
    const bool simple = !isSafe();
    if (simple != m_simple) {
        simple ? KDirWatch::self()->addDir(m_folder.toLocalFile()) : KDirWatch::self()->removeDir(m_folder.toLocalFile());
        m_simple = simple;
    }
    if (m_list)
        m_list->cancel();
    if (!simple) {
        m_lister.openUrl(m_folder, again ? KDirLister::Reload : KDirLister::NoFlags);
        return;
    }
    m_lister.stop();
    if (again)
        Q_EMIT reset();
    listAll();
}
void KdeWatch::listAll()
{
    auto *job = KIO::listDir(m_folder, KIO::HideProgressInfo, KIO::ListJob::ListFlag::IncludeHidden);
    job->setUiDelegate(nullptr);
    m_list = new JobTask(job, JobTask::Read, this);
    connect(m_list, &Task::found, this, &Watch::added);
    connect(m_list, &Task::done, this, [this](Task::End end, const QString &error) {
        if (end == Task::End::Failed)
            Q_EMIT failed(error);
        Q_EMIT done();
    });
}
KdeWatch::~KdeWatch()
{
    m_lister.disconnect(this);
    m_lister.stop();
    if (m_simple)
        KDirWatch::self()->removeDir(m_folder.toLocalFile());
}
void KdeWatch::reload()
{
    if (Guard::nameProblem(m_folder).isEmpty())
        start(true);
}
FileInfo KdeWatch::folder() const
{
    const KFileItem i = m_simple ? KFileItem(m_folder) : m_lister.rootItem();
    return i.isNull() ? FileInfo() : infoOf(i);
}

KdeSuggestions::KdeSuggestions(QObject *owner)
    : Suggestions(owner)
{
    connect(&m_completion, &KCompletion::matches, this, &Suggestions::more);
}
QStringList KdeSuggestions::find(const QString &text)
{
    m_completion.makeCompletion(text);
    return m_completion.allMatches();
}
