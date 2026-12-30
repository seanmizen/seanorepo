#include "reader.h"
#include "guard.h"
#include "jobs.h"
#include "kdefiles.h"
#include "links.h"
#include <KFileItem>
#include <KIO/JobUiDelegateFactory>
#include <KIO/OpenUrlJob>
#include <KIO/UDSEntry>
#include <KJobUiDelegate>
#include <QCoreApplication>
#include <QFileInfo>
#include <atomic>
#include <limits>
#include <mutex>
#include <thread>
#include <utility>

// KFileItem keeps its answers for all of its copies, without a lock. Thus a thread
// makes its own one from these.
namespace {
struct Source {
    QUrl url;
    KIO::UDSEntry entry;
    explicit Source(const FileInfo &f)
        : url(f.url)
        , entry(f.own.isValid() ? itemOf(f).entry() : KIO::UDSEntry())
    {
    }
    KFileItem item() const { return entry.count() ? KFileItem(entry, url, true) : KFileItem(url); }
};
}

struct DetailsTask::Link {
    struct Answer {
        qsizetype file;
        QString type, icon;
    };
    std::atomic<bool> stop = false;
    std::mutex lock; // for all below
    DetailsTask *task; // null: nobody wants the answers
    QList<Answer> ready;
    bool told = false, ended = false;

    void tell(const std::function<void()> &change) // in the thread
    {
        const std::lock_guard l(lock);
        change();
        if (task && !std::exchange(told, true))
            QMetaObject::invokeMethod(task, &DetailsTask::take, Qt::QueuedConnection);
    }
};
DetailsTask::DetailsTask(const QList<FileInfo> &files, QObject *owner)
    : Task(owner)
    , m_files(files)
    , m_link(std::make_shared<Link>())
{
    m_link->task = this;
    QList<Source> all;
    for (const FileInfo &f : files)
        all.append(Source(f));
    std::thread([link = m_link, all] {
        for (qsizetype i = 0; i < all.size() && !link->stop; ++i) {
            const KFileItem item = all[i].item();
            item.determineMimeType(); // else the two below guess, and a pipe with the name x.desktop opens
            const Link::Answer a{i, item.mimeComment(), item.iconName()};
            link->tell([&] { link->ready.append(a); });
        }
        link->tell([&] { link->ended = true; });
    }).detach();
}
DetailsTask::~DetailsTask() { stop(); }
void DetailsTask::stop()
{
    const std::lock_guard l(m_link->lock);
    m_link->stop = true;
    m_link->task = nullptr;
}
void DetailsTask::take()
{
    QList<Link::Answer> ready;
    bool ended = false;
    {
        const std::lock_guard l(m_link->lock);
        if (!m_link->task)
            return;
        m_link->told = false;
        ready = std::exchange(m_link->ready, {});
        ended = m_link->ended;
    }
    QList<FileInfo> out;
    for (const Link::Answer &a : ready) {
        FileInfo f = m_files[a.file];
        if (f.type.isEmpty() || f.link) // else the name gave it
            f.type = a.type;
        f.icon = iconOf(a.icon);
        out.append(f);
    }
    const QPointer<DetailsTask> here(this); // a slot can delete this
    if (!out.isEmpty())
        Q_EMIT found(out);
    if (here && ended)
        finish(End::Good);
}

struct Opener::Look {
    bool special = false;
    QUrl place, target;
    QString type;
};
struct Opener::Link {
    std::mutex lock;
    Opener *opener; // null after its end
};
Opener::Opener(const FileInfo &file, OpenTask *task, QWidget *window)
    : QObject(QCoreApplication::instance())
    , m_name(Location::shownName(file.url.fileName()))
    , m_task(task)
    , m_window(window)
    , m_link(std::make_shared<Link>())
{
    m_link->opener = this;
    std::thread([link = m_link, from = Source(file), known = file.own.isValid()] {
        Look look;
        look.target = from.url;
        const QString path = from.url.toLocalFile();
        const QFileInfo info(path);
        const bool here = !path.isEmpty() && info.exists();
        // KDE and the programs would wait for a pipe, or read a device without an end.
        look.special = here && !info.isDir() && !Guard::isFile(path, std::numeric_limits<qint64>::max());
        if (!look.special)
            look.place = placeInLink(from.url);
        if (!look.special && look.place.isEmpty() && (known || here)) {
            const KFileItem item = from.item();
            look.target = item.targetUrl();
            look.type = item.mimetype();
        }
        const std::lock_guard l(link->lock);
        if (link->opener)
            QMetaObject::invokeMethod(link->opener, [opener = link->opener, look] { opener->use(look); }, Qt::QueuedConnection);
    }).detach();
}
Opener::~Opener()
{
    const std::lock_guard l(m_link->lock);
    m_link->opener = nullptr;
}
void Opener::cancel()
{
    m_cancelled = true;
    if (m_work)
        m_work->cancel();
    deleteLater(); // a slot of our own signal can be the caller
}
void Opener::use(const Look &look)
{
    if (m_cancelled)
        return;
    KIO::OpenUrlJob *job = nullptr;
    if (look.special) {
        m_work = new RefusedTask(QStringLiteral("'%1' is not a normal file. It is a pipe, a socket or a device, so it cannot open.").arg(m_name), this);
    } else if (!look.place.isEmpty()) {
        m_work = new PlaceTask(look.place, this);
    } else {
        job = look.type.isEmpty() ? new KIO::OpenUrlJob(look.target) : new KIO::OpenUrlJob(look.target, look.type);
        // The delegate asks which program to use. The task gives the errors.
        job->setUiDelegate(KIO::createDefaultJobUiDelegate(KJobUiDelegate::Flags{}, m_window));
        m_work = new JobTask(job, JobTask::Change, this);
    }
    connect(m_work, &Task::found, this, [this](const QList<FileInfo> &files) {
        if (m_task)
            Q_EMIT m_task->found(files);
    });
    connect(m_work, &Task::done, this, [this](Task::End end, const QString &error) {
        deleteLater();
        if (m_task)
            m_task->end(end, error);
    });
    if (job)
        job->start(); // last, because it can fail in this call
}

OpenTask::OpenTask(const FileInfo &file, QWidget *owner)
    : Task(owner)
    , m_opener(new Opener(file, this, owner->window()))
{
}
void OpenTask::stop()
{
    if (m_opener)
        m_opener->cancel();
}
