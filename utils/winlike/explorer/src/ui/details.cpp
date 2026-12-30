#include "details.h"
#include <QTimerEvent>

Details::Details(const Files *files, QObject *parent)
    : QObject(parent)
    , m_source(files)
{
}
void Details::want(const FileInfo &file)
{
    m_wanted.append(file);
    if (!m_task && !m_soon.isActive())
        m_soon.start(0, this); // all files of one paint together
}
void Details::forget(const QUrl &file)
{
    m_asked.remove(file);
    m_wanted.removeIf([&](const FileInfo &f) { return f.url == file; });
}
void Details::clear()
{
    m_soon.stop();
    m_wanted.clear();
    m_asked.clear();
    if (m_task)
        m_task->cancel();
    m_task = nullptr;
}
void Details::timerEvent(QTimerEvent *e)
{
    if (e->timerId() == m_soon.timerId())
        next();
}
void Details::next()
{
    m_soon.stop();
    if (m_wanted.isEmpty())
        return;
    const QList<FileInfo> some = m_wanted.last(qMin(qsizetype(Together), m_wanted.size()));
    m_wanted.resize(m_wanted.size() - some.size());
    m_asked.clear();
    for (const FileInfo &f : some)
        m_asked.insert(f.url);
    m_task = m_source->readDetails(some, this);
    connect(m_task, &Task::found, this, [this](const QList<FileInfo> &files) {
        QList<FileInfo> good;
        for (const FileInfo &f : files)
            if (m_asked.remove(f.url))
                good.append(f);
        if (!good.isEmpty())
            Q_EMIT found(good);
    });
    connect(m_task, &Task::done, this, [this] {
        m_task = nullptr;
        next();
    });
}
