#include "jobs.h"
#include "kdefiles.h"
#include <KFileItem>
#include <KIO/Global>
#include <KIO/ListJob>
#include <KIO/RenameFileDialog>
#include <QWidget>

static QList<FileInfo> infos(const KFileItemList &items)
{
    QList<FileInfo> out;
    out.reserve(items.size());
    for (const KFileItem &i : items)
        out.append(infoOf(i));
    return out;
}

JobTask::JobTask(KJob *job, Kind kind, QObject *owner, std::function<FileInfo()> result)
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
        if (result)
            Q_EMIT found({result()});
        if (here)
            finish(End::Good);
    });
    if (auto *l = qobject_cast<KIO::ListJob *>(job)) {
        const QUrl folder = l->url();
        connect(l, &KIO::ListJob::entries, this, [this, folder](KIO::Job *, const KIO::UDSEntryList &list) {
            QList<FileInfo> files;
            for (const KIO::UDSEntry &e : list) {
                const QString name = e.stringValue(KIO::UDSEntry::UDS_NAME);
                if (name != QLatin1String(".") && name != QLatin1String(".."))
                    files.append(infoOf(KFileItem(e, folder, true, true)));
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
    m_lister.openUrl(folder);
}
KdeWatch::~KdeWatch()
{
    m_lister.disconnect(this);
    m_lister.stop();
}
void KdeWatch::reload() { m_lister.openUrl(m_folder, KDirLister::Reload); }
FileInfo KdeWatch::folder() const
{
    const KFileItem i = m_lister.rootItem();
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
