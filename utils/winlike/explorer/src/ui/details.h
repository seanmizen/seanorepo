// The files whose type and icon only the file itself can tell. A model asks for
// each one that shows, and gets the answer later.
#pragma once
#include "files.h"
#include <QBasicTimer>
#include <QPointer>
#include <QSet>

class Details : public QObject
{
    Q_OBJECT
public:
    Details(const Files *files, QObject *parent);
    void want(const FileInfo &file);
    void forget(const QUrl &file); // it changed or it is gone, so an old answer is wrong
    void clear();

Q_SIGNALS:
    void found(const QList<FileInfo> &files); // with the type and the icon

protected:
    void timerEvent(QTimerEvent *e) override;

private:
    void next();
    static constexpr int Together = 64; // files in one question
    const Files *m_source;
    QList<FileInfo> m_wanted; // the last ones first, because the user sees these
    QSet<QUrl> m_asked;
    QPointer<Task> m_task;
    QBasicTimer m_soon;
};
