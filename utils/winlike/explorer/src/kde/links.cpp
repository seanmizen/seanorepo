#include "links.h"
#include "guard.h"
#include "jobs.h"
#include "kdefiles.h"
#include <KCompositeJob>
#include <KDesktopFile>
#include <KIO/CopyJob>
#include <KIO/FileUndoManager>
#include <KIO/StatJob>
#include <KIO/StoredTransferJob>
#include <KJobWidgets>
#include <KUrlMimeData>
#include <QDrag>
#include <QDropEvent>
#include <QMimeData>
#include <QPixmap>
#include <QWidget>

static const QString PlacesFormat = QStringLiteral("application/x-sexplorer-places");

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
// One link after the other. For each it looks for a free name, as Windows:
// "Downloads - Shortcut", "Downloads - Shortcut (2)", ...
class LinkJob : public KCompositeJob
{
public:
    LinkJob(const QList<Crumb> &places, const QUrl &folder, QWidget *window)
        : m_places(places)
        , m_folder(folder)
    {
        KJobWidgets::setWindow(this, window);
    }
    void start() override { next(); }

protected:
    void slotResult(KJob *job) override
    {
        removeSubjob(job);
        if (!m_looking) {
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
            next();
        }
    }

public:
    QString errorString() const override { return m_message; }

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
        if (m_places.isEmpty()) {
            emitResult();
            return;
        }
        m_looking = true;
        run(KIO::stat(target(), KIO::StatJob::DestinationSide, KIO::StatNoDetails, KIO::HideProgressInfo));
    }
    void make()
    {
        m_looking = false;
        const QUrl to = target();
        auto *undo = KIO::FileUndoManager::self();
        if (!isVirtual()) {
            auto *job = KIO::linkAs(m_places.first().url, to, KIO::HideProgressInfo);
            job->setUiDelegate(nullptr); // the task gives the error, and KDE asks nothing
            undo->recordCopyJob(job);
            run(job);
            return;
        }
        const QString text = QStringLiteral("[Desktop Entry]\nType=Link\nName=%1\nURL=%2\nIcon=sexplorer\n").arg(m_places.first().name, m_places.first().url.toString());
        auto *job = KIO::storedPut(text.toUtf8(), to, -1, KIO::HideProgressInfo);
        undo->recordJob(KIO::FileUndoManager::Put, {}, to, job);
        run(job);
    }
    QList<Crumb> m_places;
    QUrl m_folder;
    int m_number = 1;
    bool m_looking = false;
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
        all.append({crumbs(u).last().name, u});
    auto *job = new LinkJob(all, folder, owner->window());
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
