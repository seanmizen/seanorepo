#include "asking.h"
#include "files.h"
#include <KIO/CopyJob>
#include <KIO/JobUiDelegate>
#include <QWidget>

namespace {
class Delegate : public KIO::JobUiDelegate
{
public:
    Delegate(QWidget *window, QObject *asking)
        : JobUiDelegate(KJobUiDelegate::AutoHandlingEnabled, window, {asking})
    {
    }
};
}

Asking::Asking(Files *files, QWidget *window)
    : m_files(files)
    , m_window(window)
{
}
void Asking::attach(KIO::CopyJob *job, Files *files, QWidget *window)
{
    if (files->onConflict)
        job->setUiDelegate(new Delegate(window, new Asking(files, window)));
}
void Asking::askUserRename(KJob *job, const QString &title, const QUrl &src, const QUrl &dest, KIO::RenameDialog_Options options, KIO::filesize_t sizeSrc,
                           KIO::filesize_t sizeDest, const QDateTime &ctimeSrc, const QDateTime &ctimeDest, const QDateTime &mtimeSrc, const QDateTime &mtimeDest)
{
    // A name that we made is taken too, so try the next one.
    if (dest == m_tried)
        return keepBoth(job, m_wanted);
    // Two normal files only. KDE knows how to ask about all the rest, for example a
    // folder and a file with one name.
    const bool two = (options & KIO::RenameDialog_Overwrite) && !(options & (KIO::RenameDialog_SourceIsDirectory | KIO::RenameDialog_DestIsDirectory | KIO::RenameDialog_OverwriteItself));
    if (!two || !m_files || !m_files->onConflict || !m_window) {
        WidgetsAskUserActionHandler::askUserRename(job, title, src, dest, options, sizeSrc, sizeDest, ctimeSrc, ctimeDest, mtimeSrc, mtimeDest);
        return;
    }
    if (m_keepAll)
        return keepBoth(job, dest);
    NameConflict c;
    c.name = Location::shownName(dest.fileName());
    c.from = m_files->shownPath(m_files->parentOf(src));
    c.to = m_files->shownPath(m_files->parentOf(dest));
    auto size = [](KIO::filesize_t s) { return s == KIO::filesize_t(-1) ? 0 : quint64(s); };
    c.newSize = size(sizeSrc);
    c.oldSize = size(sizeDest);
    c.newTime = mtimeSrc;
    c.oldTime = mtimeDest;
    c.more = options & KIO::RenameDialog_MultipleItems;
    const QPointer<Asking> here(this);
    const QPointer<KJob> work(job); // each of them can end before the answer
    m_files->onConflict(c, m_window, [here, work, dest, more = c.more](ConflictAnswer a) {
        if (!here || !work)
            return;
        const bool all = a.forAll && more;
        switch (a.what) {
        case ConflictAnswer::Replace: Q_EMIT here->askUserRenameResult(all ? KIO::Result_OverwriteAll : KIO::Result_Overwrite, dest, work); return;
        case ConflictAnswer::Skip:
            // One file alone: to skip it is to stop.
            Q_EMIT here->askUserRenameResult(!more ? KIO::Result_Cancel : all ? KIO::Result_AutoSkip : KIO::Result_Skip, dest, work);
            return;
        case ConflictAnswer::KeepBoth:
            here->m_keepAll = all;
            here->keepBoth(work, dest);
            return;
        case ConflictAnswer::Cancel: break;
        }
        Q_EMIT here->askUserRenameResult(KIO::Result_Cancel, dest, work);
    });
}
// "a (2).txt", as Windows. The job looks if that name is free, and else it asks again.
void Asking::keepBoth(KJob *job, const QUrl &wanted)
{
    if (wanted != m_wanted) {
        m_wanted = wanted;
        m_number = 1;
    }
    const QString name = wanted.fileName();
    const qsizetype dot = name.lastIndexOf(QLatin1Char('.')), end = dot > 0 ? name.size() - dot : 0;
    m_tried = wanted.adjusted(QUrl::RemoveFilename);
    m_tried.setPath(m_tried.path() + name.chopped(end) + QStringLiteral(" (%1)").arg(++m_number) + name.right(end));
    // Never inside the question of the job.
    QMetaObject::invokeMethod(this, [this, work = QPointer<KJob>(job), to = m_tried] {
        if (work)
            Q_EMIT askUserRenameResult(KIO::Result_Rename, to, work);
    }, Qt::QueuedConnection);
}
