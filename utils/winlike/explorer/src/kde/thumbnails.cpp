#include "thumbnails.h"
#include "guard.h"
#include "kdefiles.h"
#include <KConfigGroup>
#include <KIO/PreviewJob>
#include <KSharedConfig>
#include <QDir>
#include <QEventLoop>
#include <QHash>
#include <QMutex>
#include <QPixmap>
#include <QPointer>
#include <QStandardPaths>
#include <QThread>
#include <array>

struct Thumbnails::Link {
    QMutex lock;
    Thumbnails *owner;        // null after its end
    Worker *worker = nullptr; // only while its thread runs
    QEventLoop *loop = nullptr;
    QList<std::function<void(Worker *)>> early; // what came before the worker
};

// Lives in the thread. KIO keeps its own data for each thread. The files are new
// objects here, because KFileItem reads the disk later and is not for two threads.
class Thumbnails::Worker : public QObject
{
public:
    explicit Worker(std::shared_ptr<Link> link)
        : m_link(std::move(link))
    {
        // KIO makes only the last directory of this path.
        const QString kept = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation) + QStringLiteral("/thumbnails");
        if (!QDir(kept).exists() && QDir().mkpath(kept))
            QFile::setPermissions(kept, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
    }
    ~Worker() override
    {
        for (const int number : m_jobs.keys())
            stop(number);
    }
    void start(int number, const QList<QUrl> &files, int pixels, bool network)
    {
        // The user chooses the kinds of files in Dolphin.
        const QStringList kinds = KSharedConfig::openConfig(QStringLiteral("dolphinrc"))->group(QStringLiteral("PreviewSettings")).readEntry("Plugins", KIO::PreviewJob::defaultPlugins());
        // KIO does the files of a job one after the other, and waits 20 s for a bad
        // PDF file. So the other files go on in a different job.
        std::array<KFileItemList, Together> lanes;
        for (qsizetype i = 0; i < files.size(); ++i)
            lanes[i % Together].append(KFileItem(files[i]));
        QList<QPointer<KIO::PreviewJob>> &jobs = m_jobs[number];
        for (const KFileItemList &items : lanes) {
            if (items.isEmpty())
                continue;
            auto *job = new KIO::PreviewJob(items, QSize(pixels, pixels), &kinds);
            job->setDevicePixelRatio(1);
            job->setIgnoreMaximumSize(network); // KIO has a limit of 0 bytes for the network
            connect(job, &KIO::PreviewJob::gotPreview, this, [this, number](const KFileItem &file, const QPixmap &p) {
                tell([number, url = file.url(), image = p.toImage()](Thumbnails *t) { Q_EMIT t->picture(number, url, image); });
            });
            connect(job, &KJob::result, this, [this, number, job] { // a file without a picture is no error
                const auto it = m_jobs.find(number);
                if (it == m_jobs.end())
                    return;
                it->removeOne(job);
                if (it->isEmpty())
                    end(number);
            });
            jobs.append(job);
        }
        if (jobs.isEmpty())
            end(number);
    }
    void stop(int number)
    {
        for (const QPointer<KIO::PreviewJob> &j : m_jobs.take(number))
            if (j)
                j->kill();
    }

private:
    static constexpr int Together = 3;
    void end(int number)
    {
        m_jobs.remove(number);
        tell([number](Thumbnails *t) { Q_EMIT t->ended(number); });
    }
    void tell(std::function<void(Thumbnails *)> what)
    {
        const QMutexLocker l(&m_link->lock);
        if (Thumbnails *t = m_link->owner)
            QMetaObject::invokeMethod(t, [t, what] { what(t); }, Qt::QueuedConnection);
    }
    std::shared_ptr<Link> m_link;
    QHash<int, QList<QPointer<KIO::PreviewJob>>> m_jobs;
};

Thumbnails::Thumbnails(QObject *parent)
    : QObject(parent)
    , m_link(std::make_shared<Link>())
{
    m_link->owner = this;
}
Thumbnails::~Thumbnails()
{
    {
        const QMutexLocker l(&m_link->lock);
        m_link->owner = nullptr;
        if (m_link->worker)
            QMetaObject::invokeMethod(m_link->loop, &QEventLoop::quit, Qt::QueuedConnection);
    }
    // The program must not end before the thread. A disk that never answers is the
    // exception: then the thread stays.
    if (m_thread && m_thread->wait(LastWait))
        delete m_thread;
}
void Thumbnails::run(std::function<void(Worker *)> work)
{
    if (!m_thread) {
        m_thread = QThread::create([link = m_link] {
            Worker w(link);
            QEventLoop loop;
            QList<std::function<void(Worker *)>> early;
            {
                const QMutexLocker l(&link->lock);
                if (!link->owner)
                    return;
                link->worker = &w;
                link->loop = &loop;
                early = std::exchange(link->early, {});
            }
            for (const auto &e : std::as_const(early))
                e(&w);
            loop.exec();
            const QMutexLocker l(&link->lock);
            link->worker = nullptr;
        });
        m_thread->start();
    }
    const QMutexLocker l(&m_link->lock);
    if (Worker *w = m_link->worker)
        QMetaObject::invokeMethod(w, [w, work] { work(w); }, Qt::QueuedConnection);
    else
        m_link->early.append(work);
}
int Thumbnails::ask(const QList<QUrl> &files, int pixels, bool network)
{
    const int number = ++m_next;
    run([=](Worker *w) { w->start(number, files, pixels, network); });
    return number;
}
void Thumbnails::cancel(int number)
{
    run([number](Worker *w) { w->stop(number); });
}

namespace {
class ThumbnailTask : public Task
{
public:
    // `files` has the place that KIO reads, and the URL that the user interface knows.
    ThumbnailTask(Thumbnails *from, const QHash<QUrl, QUrl> &files, const QList<QUrl> &order, int pixels, bool network, QObject *owner)
        : Task(owner)
        , m_from(from)
        , m_number(from->ask(order, pixels, network))
    {
        connect(from, &Thumbnails::picture, this, [this, files](int n, const QUrl &file, const QImage &p) {
            if (n == m_number)
                Q_EMIT picture(files.value(file), p);
        });
        connect(from, &Thumbnails::ended, this, [this](int n) {
            if (n != m_number)
                return;
            m_ended = true;
            finish(End::Good);
        });
    }
    ~ThumbnailTask() override { stop(); }

protected:
    void stop() override
    {
        if (m_from && !std::exchange(m_ended, true))
            m_from->cancel(m_number);
    }

private:
    const QPointer<Thumbnails> m_from;
    const int m_number;
    bool m_ended = false;
};
}

Task *KdeFiles::thumbnails(const QList<FileInfo> &files, int pixels, bool network, QObject *owner)
{
    const auto mounts = Guard::networkMounts();
    auto isFar = [&](const QUrl &u) {
        if (!u.isLocalFile())
            return true;
        const QString path = u.toLocalFile();
        return std::any_of(mounts.cbegin(), mounts.cend(), [&](const QString &m) { return path == m || path.startsWith(m + QLatin1Char('/')); });
    };
    QHash<QUrl, QUrl> known;
    QList<QUrl> order;
    for (const FileInfo &f : files) {
        const QUrl from = itemOf(f).mostLocalUrl(); // a file in the bin has a path too
        if (!problemOf(f.url).isEmpty() || (!network && isFar(from)))
            continue;
        known.insert(from, f.url);
        order.append(from);
    }
    return new ThumbnailTask(m_thumbnails, known, order, pixels, network, owner);
}
