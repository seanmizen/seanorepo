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
    // A copy of a file over itself is no question: it gets a free name.
    static void attach(KIO::CopyJob *job, Files *files, QWidget *window);

    void askUserRename(KJob *job, const QString &title, const QUrl &src, const QUrl &dest, KIO::RenameDialog_Options options, KIO::filesize_t sizeSrc,
                       KIO::filesize_t sizeDest, const QDateTime &ctimeSrc = {}, const QDateTime &ctimeDest = {}, const QDateTime &mtimeSrc = {},
                       const QDateTime &mtimeDest = {}) override;

private:
    Asking(Files *files, QWidget *window);
    enum class Name { Number, Copy }; // "a (2).txt", or "a - Copy.txt" and then "a - Copy (2).txt"
    void keepBoth(KJob *job, const QUrl &wanted, Name kind = Name::Number, bool folder = false);
    void tryNext(KJob *job);
    QPointer<Files> m_files;
    QPointer<QWidget> m_window;
    bool m_keepAll = false;
    QUrl m_tried; // the last name
    QUrl m_folder; // m_tried is m_base, m_number and m_end in this folder
    QString m_base, m_end;
    int m_number = 1;
};
