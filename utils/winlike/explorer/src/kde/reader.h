// What only the file itself can tell: its type, its icon, and the place in a link.
// Each question has its own thread, because a disk that never answers keeps the
// thread. Nobody waits for it.
#pragma once
#include "files.h"
#include <QPointer>
#include <QWidget>
#include <functional>
#include <memory>

// The type and the icon of each file. Files::readDetails() is the interface.
class DetailsTask : public Task
{
    Q_OBJECT
public:
    DetailsTask(const QList<FileInfo> &files, QObject *owner);
    ~DetailsTask() override;

protected:
    void stop() override;

private:
    struct Link;
    void take();
    QList<FileInfo> m_files;
    std::shared_ptr<Link> m_link;
};

// Opens a file with its program, after a look at the file. The end of the owner
// does not stop it, and cancel() does. So the work is not a child of the task.
class Opener;
class OpenTask : public Task
{
    Q_OBJECT
public:
    OpenTask(const FileInfo &file, QWidget *owner);
    void end(End end, const QString &error) { finish(end, error); }

protected:
    void stop() override;

private:
    QPointer<Opener> m_opener;
};
class Opener : public QObject
{
    Q_OBJECT
public:
    Opener(const FileInfo &file, OpenTask *task, QWidget *window);
    ~Opener() override;
    void cancel(); // and its end

private:
    struct Look; // what the thread found
    struct Link;
    void use(const Look &look);
    bool m_cancelled = false;
    const QString m_name;
    QPointer<OpenTask> m_task;
    QPointer<QWidget> m_window;
    QPointer<Task> m_work;
    std::shared_ptr<Link> m_link;
};

QIcon iconOf(const QString &name); // of the icon theme. Main thread only
