// The Recycle Bin. KDE keeps it as the place "trash:/", and each deleted file
// there knows its old path and when it went.
#pragma once
#include <KCompositeJob>
#include <QList>
#include <QUrl>
class KFileItem;
class QWidget;
class Files;
struct FileInfo;

namespace Bin {
QUrl url();
bool holds(const QUrl &file);
void fill(FileInfo &file, const KFileItem &item); // what only a file in the bin has
}

// Puts files back, one after the other. KDE alone refuses if the old folder is
// gone, or if a different file has the name now. Windows makes the folder, and
// asks about the file. It never replaces a file without that question.
class RestoreJob : public KCompositeJob
{
public:
    struct Step { QUrl file, to; };
    RestoreJob(const QList<Step> &steps, ::Files *files, QWidget *window);
    void start() override;
    QString errorString() const override { return m_message; }

protected:
    void slotResult(KJob *job) override;

private:
    enum { Folder, Back, Ask } m_step = Folder;
    void next();
    void run(KJob *job);
    QList<Step> m_files;
    ::Files *m_source; // KJob has a different "Files"
    QString m_message;
};
