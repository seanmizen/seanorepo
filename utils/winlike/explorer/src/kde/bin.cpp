#include "bin.h"
#include "asking.h"
#include "fileinfo.h"
#include "kdefiles.h"
#include <KFileItem>
#include <KIO/CopyJob>
#include <KIO/Global>
#include <KIO/MkpathJob>
#include <KIO/RestoreJob>
#include <KJobWidgets>
#include <QWidget>

QUrl Bin::url() { return QUrl(QStringLiteral("trash:/")); }
bool Bin::holds(const QUrl &file) { return file.scheme() == QLatin1String("trash"); }
void Bin::fill(FileInfo &file, const KFileItem &item)
{
    const KIO::UDSEntry e = item.entry();
    const QString from = e.stringValue(KIO::UDSEntry::UDS_EXTRA);
    if (from.isEmpty())
        return; // it is in a deleted folder
    file.name = item.text(); // KDE puts a number before the real name
    file.original = QUrl::fromLocalFile(from);
    file.deleted = QDateTime::fromString(e.stringValue(KIO::UDSEntry::UDS_EXTRA + 1), Qt::ISODate).toUTC();
}

RestoreJob::RestoreJob(const QList<Step> &steps, ::Files *files, QWidget *window)
    : m_files(steps)
    , m_source(files)
{
    KJobWidgets::setWindow(this, window);
}
void RestoreJob::start() { next(); }
void RestoreJob::run(KJob *job)
{
    KJobWidgets::setWindow(job, KJobWidgets::window(this));
    addSubjob(job);
}
void RestoreJob::next()
{
    if (m_files.isEmpty()) {
        emitResult();
        return;
    }
    m_step = Folder; // no work if the folder is there
    run(KIO::mkpath(m_files.first().to.adjusted(QUrl::RemoveFilename | QUrl::StripTrailingSlash), QUrl(), KIO::HideProgressInfo));
}
void RestoreJob::slotResult(KJob *job)
{
    removeSubjob(job);
    const Step file = m_files.first();
    const int error = job->error();
    if (m_step == Folder && !error) {
        m_step = Back;
        auto *back = KIO::restoreFromTrash({file.file});
        back->setUiDelegate(nullptr); // the task gives the error
        run(back);
        return;
    }
    if (m_step == Back && (error == KIO::ERR_FILE_ALREADY_EXIST || error == KIO::ERR_DIR_ALREADY_EXIST)) {
        m_step = Ask;
        auto *move = KIO::moveAs(file.file, file.to); // it asks: replace, skip or keep both
        if (QWidget *window = KJobWidgets::window(this))
            Asking::attach(move, m_source, window);
        run(move);
        return;
    }
    if (error) {
        setError(error);
        setErrorText(job->errorText());
        m_message = job->errorString();
        emitResult();
        return;
    }
    m_files.removeFirst();
    next();
}
