// The work of KIO as a Task, a Watch and Suggestions.
#pragma once
#include "files.h"
#include <KDirLister>
#include <KUrlCompletion>
#include <QPointer>
#include <QTimer>
#include <functional>
class KJob;

class JobTask : public Task
{
    Q_OBJECT
public:
    enum Kind { Read, Change };
    // `result` runs when the job ends well, and its files go to found().
    // `hiddenToo` is for the list of a folder.
    JobTask(KJob *job, Kind kind, QObject *owner, std::function<QList<FileInfo>()> result = {}, bool hiddenToo = true);
    ~JobTask() override;

protected:
    void stop() override;

private:
    QPointer<KJob> m_job;
    Kind m_kind;
};

// The dialog of KDE for a new name.
class RenameTask : public Task
{
    Q_OBJECT
public:
    RenameTask(const QList<FileInfo> &files, QWidget *owner);

protected:
    void stop() override;

private:
    QPointer<QWidget> m_dialog;
};

// The answer when a file is a link to a place of location.h.
class PlaceTask : public Task
{
    Q_OBJECT
public:
    PlaceTask(const QUrl &place, QObject *owner);

protected:
    void stop() override {}
};

// The answer when we refuse the work.
class RefusedTask : public Task
{
    Q_OBJECT
public:
    RefusedTask(const QString &why, QObject *owner);

protected:
    void stop() override {}
};

// KCoreDirLister does the work, but not in a folder whose list of hidden names is
// not a normal file: it opens that file on this thread and waits. There, a
// simple list of the folder takes its place, new after each change.
class KdeWatch : public Watch
{
    Q_OBJECT
public:
    KdeWatch(const QUrl &folder, QWidget *owner);
    ~KdeWatch() override;
    void reload() override;
    FileInfo folder() const override;

private:
    void start(bool again);
    bool isSafe() const;
    void listAll();
    QUrl m_folder;
    KDirLister m_lister;
    bool m_simple = false;
    QPointer<Task> m_list;
    QTimer m_soon;
};

class KdeSuggestions : public Suggestions
{
    Q_OBJECT
public:
    explicit KdeSuggestions(QObject *owner);
    void setFolder(const QUrl &folder) override { m_completion.setDir(folder); }
    QStringList find(const QString &text) override;

private:
    KUrlCompletion m_completion{KUrlCompletion::DirCompletion};
};
