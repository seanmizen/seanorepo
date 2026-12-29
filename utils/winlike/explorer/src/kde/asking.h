// The question "replace or skip?" of the jobs of KDE, in our own window.
#pragma once
#include <KIO/WidgetsAskUserActionHandler>
#include <QPointer>
class Files;
namespace KIO { class CopyJob; }

class Asking : public KIO::WidgetsAskUserActionHandler
{
    Q_OBJECT
public:
    // Before the job starts. Without Files::onConflict, KDE asks in its own window.
    static void attach(KIO::CopyJob *job, Files *files, QWidget *window);

    void askUserRename(KJob *job, const QString &title, const QUrl &src, const QUrl &dest, KIO::RenameDialog_Options options, KIO::filesize_t sizeSrc,
                       KIO::filesize_t sizeDest, const QDateTime &ctimeSrc = {}, const QDateTime &ctimeDest = {}, const QDateTime &mtimeSrc = {},
                       const QDateTime &mtimeDest = {}) override;

private:
    Asking(Files *files, QWidget *window);
    void keepBoth(KJob *job, const QUrl &wanted);
    QPointer<Files> m_files;
    QPointer<QWidget> m_window;
    bool m_keepAll = false;
    QUrl m_wanted, m_tried; // the name of the file, and the last one with a number
    int m_number = 1;
};
