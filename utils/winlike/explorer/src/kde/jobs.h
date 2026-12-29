// The work of KIO as a Task, a Watch and Suggestions.
#pragma once
#include "files.h"
#include <KDirLister>
#include <KUrlCompletion>
#include <QPointer>
#include <functional>
class KJob;

class JobTask : public Task
{
    Q_OBJECT
public:
    enum Kind { Read, Change };
    // `result` runs when the job ends well, and its files go to found().
    JobTask(KJob *job, Kind kind, QObject *owner, std::function<FileInfo()> result = {});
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

class KdeWatch : public Watch
{
    Q_OBJECT
public:
    KdeWatch(const QUrl &folder, QWidget *owner);
    ~KdeWatch() override;
    void reload() override;
    FileInfo folder() const override;

private:
    QUrl m_folder;
    KDirLister m_lister;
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
